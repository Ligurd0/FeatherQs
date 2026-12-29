pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import qs.modules.common
import qs.modules.common.functions

Singleton {
    id: root

    readonly property MprisPlayer activePlayer: MprisController.activePlayer

    property int consumerCount: 0
    readonly property bool active: consumerCount > 0
    property bool _stale: true
    property string _loadedTrackKey: ""
    property var _lyricsCache: ({})
    property var _lyricsCacheOrder: []
    property string _pendingLyricsKey: ""
    property string currentTrackQuality: ""
    property string currentTrackQualityKey: ""
    signal trackQualityResolved(string trackKey, string quality)

    function _cacheLyricsPayload(key, payload) {
        if (!key || !payload) return
        const st = payload.status ?? ""
        if (st !== "ok" && st !== "instrumental") return
        const cache = root._lyricsCache
        const order = root._lyricsCacheOrder
        const existingIdx = order.indexOf(key)
        if (existingIdx !== -1) {
            order.splice(existingIdx, 1)
        }
        cache[key] = payload
        order.push(key)
        while (order.length > 48) {
            const oldest = order.shift()
            delete cache[oldest]
        }
    }

    property var lyricsLines: []
    property var displayLines: []
    property int activeIndex: -1
    property int chronActiveIndex: -1
    property int focusIndex: -1
    property var activeRowMap: ({})
    property var activeRows: []
    property var _rowForChron: []
    property var _focusForChron: []
    property var _heldLeadForChron: []
    property var _maxEndPrefix: []
    property bool hasPositionSync: false
    property string status: "loading"
    property bool wordSynced: false
    property bool isPlain: false
    property int trackRevision: 0
    property real playbackRate: 1.0
    property var slots: ["", "", "", "", "", "", ""]

    readonly property int before: 3
    readonly property int after:  3
    readonly property int total:  7

    function isMornyePlayer(p) {
        if (!p) return false
        const id = String(p.identity ?? "").toLowerCase()
        const entry = String(p.desktopEntry ?? "").toLowerCase()
        return id.includes("mornye") || entry.includes("mornye")
    }

    function trackUrlFor(p) {
        return String(p?.metadata?.["xesam:url"] ?? "")
    }

    function currentTrackKey() {
        const p = root.activePlayer
        const title = p?.trackTitle ?? ""
        const artist = p?.trackArtist ?? ""
        const duration = Math.floor(p?.length ?? 0)
        const url = root.trackUrlFor(p)
        const isMornye = root.isMornyePlayer(p) ? 1 : 0
        return `${artist}|${title}|${duration}|${url}|${isMornye}`
    }

    function acquire() {
        const wasInactive = root.consumerCount === 0
        root.consumerCount += 1
        if (wasInactive) {
            const key = root.currentTrackKey()
            if (root._stale || key !== root._loadedTrackKey || (root.status === "loading" && !lyricsProc.running)) {
                root.restartLyrics()
            } else {
                if (root.synced) root.update()
                root.resync()
                if (root.playing) settleSyncTimer.restart()
            }
        }
    }

    function release() {
        if (root.consumerCount > 0) root.consumerCount -= 1
        if (root.consumerCount === 0) {
            boundaryTimer.stop()
            root._nextBoundaryPos = -1
            settleSyncTimer.stop()
            retrySyncTimer.stop()
            seekConfirmTimer.stop()
            restartDebounce.stop()
            root._seekGuardUntil = 0
            root._dbusReqSeq += 1
            dbusPosProc.running = false
        }
    }

    function buildSlots(idx) {
        let result = []
        const lines = root.lyricsLines
        for (let i = 0; i < root.total; i++) {
            let lineIdx = idx - root.before + i
            if (lineIdx >= 0 && lineIdx < lines.length) {
                const entry = lines[lineIdx]
                if (entry.gap) {
                    result.push(i === root.before ? "···" : "")
                } else {
                    result.push(entry.text || "♪")
                }
            } else {
                result.push("")
            }
        }
        return result
    }

    readonly property bool playing: root.activePlayer?.isPlaying ?? false
    readonly property bool synced: root.status === "ok" && !root.isPlain && root.lyricsLines.length > 0
    readonly property real leadSeconds: root.wordSynced ? 0.02 : 0.14

    readonly property real _catchUpWindow: 0.45
    property real basePosition: 0
    property real baseTime: Date.now()
    property real _anchorPos: 0
    property real _anchorTime: Date.now()
    property real _catchUpRate: 1.0
    property bool _clockPlaying: false
    property double _seekGuardUntil: 0
    property real _nextBoundaryPos: -1
    property int _dbusReqSeq: 0
    property int _dbusRetryCount: 0
    property bool _hasInitialSync: false
    property double _trackSwitchTime: 0
    property real _preSwitchPos: 0
    property var _trackedActivePlayer: null
    property string _trackedActiveTrackId: ""
    property string _trackedActiveTrackUrl: ""
    readonly property string _activeTrackId: String(root.activePlayer?.metadata?.["mpris:trackid"] ?? "")
    readonly property string _activeTrackUrl: String(root.activePlayer?.metadata?.["xesam:url"] ?? "")

    on_ActiveTrackIdChanged: {
        const nextId = root._activeTrackId
        if (root._trackedActivePlayer !== root.activePlayer) {
            root._trackedActivePlayer = root.activePlayer
            root._trackedActiveTrackId = nextId
            root._trackedActiveTrackUrl = root._activeTrackUrl
            return
        }
        if (root._trackedActiveTrackId.length > 0 && nextId.length > 0 && nextId !== root._trackedActiveTrackId) {
            root._trackedActiveTrackId = nextId
            root._handleTrackMetadataChange()
            return
        }
        if (nextId.length > 0) root._trackedActiveTrackId = nextId
    }

    on_ActiveTrackUrlChanged: {
        const nextUrl = root._activeTrackUrl
        if (root._trackedActivePlayer !== root.activePlayer) {
            root._trackedActivePlayer = root.activePlayer
            root._trackedActiveTrackId = root._activeTrackId
            root._trackedActiveTrackUrl = nextUrl
            return
        }
        if (root._trackedActiveTrackUrl.length > 0 && nextUrl.length > 0 && nextUrl !== root._trackedActiveTrackUrl) {
            root._trackedActiveTrackUrl = nextUrl
            root._handleTrackMetadataChange()
            return
        }
        if (nextUrl.length > 0) root._trackedActiveTrackUrl = nextUrl
    }

    function _runningPosAt(nowMs) {
        const elapsed = Math.max(0, (nowMs - root._anchorTime) / 1000.0)
        const paced = Math.min(elapsed, root._catchUpWindow)
        const rate = (root.playbackRate > 0 && isFinite(root.playbackRate)) ? root.playbackRate : 1.0
        return Math.max(0, root._anchorPos + (elapsed + paced * (root._catchUpRate - 1.0)) * rate)
    }

    function currentPosition() {
        return root._clockPlaying ? root._runningPosAt(Date.now()) : root._anchorPos
    }

    onPlayingChanged: {
        const now = Date.now()
        root._dbusRetryCount = 0
        retrySyncTimer.stop()
        if (!root.playing) {
            if (root._clockPlaying) {
                root._anchorPos = root._runningPosAt(now)
            }
            root._anchorTime = now
            root._catchUpRate = 1.0
            root._clockPlaying = false
            root.basePosition = root._anchorPos
            root.baseTime = now
            boundaryTimer.stop()
            settleSyncTimer.stop()
            root._nextBoundaryPos = -1
            if (root.active) root._queryDbusPosition(false)
        } else {
            root._anchorTime = now
            root._catchUpRate = 1.0
            root._clockPlaying = true
            root.basePosition = root._anchorPos
            root.baseTime = now
            if (root.active) {
                if (root.synced) root.update()
                root._queryDbusPosition(false)
                settleSyncTimer.restart()
            }
        }
    }

    function _snapToPosition(posSeconds) {
        let clamped = Math.max(0, posSeconds)
        const len = root.activePlayer?.length ?? 0
        if (len > 0 && isFinite(len)) clamped = Math.min(len, clamped)
        const now = Date.now()
        root._anchorPos = clamped
        root._anchorTime = now
        root._catchUpRate = 1.0
        root._clockPlaying = root.playing
        root._hasInitialSync = true
        if (!root.hasPositionSync) root.hasPositionSync = true
        root.basePosition = clamped
        root.baseTime = now
        root.update()
    }

    function _applyAuthoritativePosition(reportedSeconds, isPlaying) {
        const reported = Math.max(0, reportedSeconds)
        const predicted = root.currentPosition()
        const drift = reported - predicted
        const now = Date.now()
        if (!root._hasInitialSync || !isPlaying || Math.abs(drift) >= 0.18) {
            root._snapToPosition(reported)
        } else if (Math.abs(drift) >= 0.015) {
            root._anchorPos = predicted
            root._anchorTime = now
            root._clockPlaying = isPlaying
            root._catchUpRate = Math.max(0.72, Math.min(1.35, 1.0 + drift / root._catchUpWindow))
            if (!root.hasPositionSync) root.hasPositionSync = true
            root.basePosition = predicted
            root.baseTime = now
            root.update()
        } else {
            if (Math.abs(root._catchUpRate - 1.0) > 0.001) {
                root._anchorPos = predicted
                root._anchorTime = now
                root._catchUpRate = 1.0
                root.update()
            }
            if (!root.hasPositionSync && root._hasInitialSync) root.hasPositionSync = true
        }
    }

    function _queryDbusPosition(allowDuringSeekGuard) {
        if (!root.active || !root.activePlayer) return
        const bus = String(root.activePlayer.dbusName ?? "")
        if (!bus) {
            root.playbackRate = root.activePlayer.rate ?? 1.0
            root._applyAuthoritativePosition(root.activePlayer.position ?? 0, root.playing)
            return
        }
        root._dbusReqSeq += 1
        dbusPosProc.running = false
        dbusPosProc._allowDuringSeekGuard = Boolean(allowDuringSeekGuard)
        dbusPosProc._reqSeq = root._dbusReqSeq
        dbusPosProc._reqTime = Date.now()
        dbusPosProc._reqPlayer = root.activePlayer
        dbusPosProc._reqTrackKey = root.currentTrackKey()
        dbusPosProc.command = [
            "dbus-send",
            "--print-reply",
            `--dest=${bus}`,
            "/org/mpris/MediaPlayer2",
            "org.freedesktop.DBus.Properties.GetAll",
            "string:org.mpris.MediaPlayer2.Player"
        ]
        dbusPosProc.running = true
    }

    function resync() {
        if (!root.active || !root.activePlayer) return
        if (String(root.activePlayer.dbusName ?? "").length > 0) {
            root._queryDbusPosition(false)
        } else if (!root._hasInitialSync) {
            root._snapToPosition(root.activePlayer.position ?? 0)
        }
    }

    function scheduleResync() {
        if (root.active) seekConfirmTimer.restart()
    }

    function notifySeek(targetSeconds) {
        root._trackSwitchTime = 0
        root._preSwitchPos = 0
        root._dbusReqSeq += 1
        dbusPosProc.running = false
        settleSyncTimer.stop()
        retrySyncTimer.stop()
        root._dbusRetryCount = 0
        root._seekGuardUntil = Date.now() + 450
        root._snapToPosition(targetSeconds)
        if (root.active) seekConfirmTimer.restart()
    }

    function notifyTrackReset(prevPosHint) {
        const now = Date.now()
        const curPos = Math.max(0, root.currentPosition())
        const hintPos = (prevPosHint !== undefined && isFinite(prevPosHint)) ? Math.max(0, prevPosHint) : 0
        const staleCandidate = Math.max(curPos, hintPos)
        if (root._trackSwitchTime > 0 && (now - root._trackSwitchTime) < 600) {
            root._preSwitchPos = Math.max(root._preSwitchPos, staleCandidate)
        } else {
            root._preSwitchPos = staleCandidate
        }
        root._trackSwitchTime = now
        root._dbusReqSeq += 1
        dbusPosProc.running = false
        settleSyncTimer.stop()
        retrySyncTimer.stop()
        seekConfirmTimer.stop()
        boundaryTimer.stop()
        root._seekGuardUntil = 0
        root._nextBoundaryPos = -1
        root._dbusRetryCount = 0
        root.hasPositionSync = false
        root._hasInitialSync = false
        root._anchorPos = 0
        root._anchorTime = now
        root._catchUpRate = 1.0
        root._clockPlaying = root.playing
        root.basePosition = 0
        root.baseTime = now
    }

    function _resetLyricsState() {
        boundaryTimer.stop()
        root.lyricsLines = []
        root.displayLines = []
        root.activeIndex = -1
        root.chronActiveIndex = -1
        root.focusIndex = -1
        root.activeRowMap = ({})
        root.activeRows = []
        root._rowForChron = []
        root._focusForChron = []
        root._heldLeadForChron = []
        root._maxEndPrefix = []
        root._nextBoundaryPos = -1
        root.slots = ["", "", "", "", "", "", ""]
    }

    function _resetTimelineState() {
        root._resetLyricsState()
        const now = Date.now()
        root.hasPositionSync = false
        root._hasInitialSync = false
        root._catchUpRate = 1.0
        root._clockPlaying = false
        root._anchorPos = 0
        root._anchorTime = now
        root.basePosition = 0
        root.baseTime = now
        root._dbusRetryCount = 0
    }

    function _buildDisplayLayout(lines, isPlainMode) {
        if (!lines || lines.length === 0) {
            root.displayLines = []
            root._rowForChron = []
            root._focusForChron = []
            root._heldLeadForChron = []
            root._maxEndPrefix = []
            return
        }
        if (isPlainMode) {
            const out = []
            const rowFor = []
            const focusFor = []
            const heldFor = []
            for (let i = 0; i < lines.length; i++) {
                const copy = Object.assign({}, lines[i])
                copy._chronIdx = i
                copy._leadRow = i
                copy._focusRow = i
                copy.hasBackingBelow = false
                out.push(copy)
                rowFor.push(i)
                focusFor.push(i)
                heldFor.push(-1)
            }
            root.displayLines = out
            root._rowForChron = rowFor
            root._focusForChron = focusFor
            root._heldLeadForChron = heldFor
            root._maxEndPrefix = []
            return
        }

        const n = lines.length
        const leads = {}
        for (let i = 0; i < n; i++) {
            const l = lines[i]
            if (!l.bg && l.vocalGroup !== null && l.vocalGroup !== undefined) {
                leads[l.vocalGroup] = i
            }
        }

        const leadForChron = new Array(n)
        const backing = {}
        let previousLead = -1
        for (let i = 0; i < n; i++) {
            leadForChron[i] = i
            const l = lines[i]
            if (!l.bg) {
                if (!l.gap && l.text && l.text.length > 0) previousLead = i
                continue
            }
            const hasGroup = (l.vocalGroup !== null && l.vocalGroup !== undefined)
            const lead = hasGroup
                ? (Object.prototype.hasOwnProperty.call(leads, l.vocalGroup) ? leads[l.vocalGroup] : -1)
                : previousLead
            if (lead < 0) continue
            leadForChron[i] = lead
            if (!backing[lead]) backing[lead] = []
            backing[lead].push(i)
        }

        const lineOrder = []
        for (let i = 0; i < n; i++) {
            if (leadForChron[i] !== i) continue
            lineOrder.push(i)
            const bs = backing[i]
            if (bs) {
                for (let k = 0; k < bs.length; k++) lineOrder.push(bs[k])
            }
        }

        const rowForChron = new Array(n).fill(0)
        for (let row = 0; row < lineOrder.length; row++) {
            rowForChron[lineOrder[row]] = row
        }

        const focusForChron = new Array(n).fill(0)
        let latestLead = 0
        let latestLeadStart = NaN
        for (let i = 0; i < n; i++) {
            const l = lines[i]
            if (!l.bg && l.time !== latestLeadStart) {
                latestLead = i
                latestLeadStart = l.time
            }
            focusForChron[i] = (l.bg && leadForChron[i] > latestLead) ? leadForChron[i] : latestLead
        }

        const heldLeadForChron = new Array(n).fill(-1)
        let heldLead = -1
        for (let i = 0; i < n; i++) {
            const l = lines[i]
            if (!l.bg && !l.gap && l.text && l.text.length > 0 && (heldLead < 0 || l.time !== lines[heldLead].time)) {
                heldLead = i
            }
            heldLeadForChron[i] = heldLead
        }

        const out = []
        for (let row = 0; row < lineOrder.length; row++) {
            const ci = lineOrder[row]
            const nextHasBacking = (
                row + 1 < lineOrder.length
                && Boolean(lines[lineOrder[row + 1]].bg)
                && leadForChron[lineOrder[row + 1]] === leadForChron[ci]
            )
            const copy = Object.assign({}, lines[ci])
            copy._chronIdx = ci
            copy._leadRow = rowForChron[leadForChron[ci]]
            copy._focusRow = rowForChron[focusForChron[ci]]
            copy.hasBackingBelow = nextHasBacking
            out.push(copy)
        }

        const maxEndPrefix = new Array(n)
        let runningMaxEnd = -1
        for (let i = 0; i < n; i++) {
            const l = lines[i]
            if (!l.gap && l.text && l.text.length > 0 && l.knownEnd && l.end > runningMaxEnd) {
                runningMaxEnd = l.end
            }
            maxEndPrefix[i] = runningMaxEnd
        }

        root.displayLines = out
        root._rowForChron = rowForChron
        root._focusForChron = focusForChron
        root._heldLeadForChron = heldLeadForChron
        root._maxEndPrefix = maxEndPrefix
    }

    function indexAt(pos) {
        const lines = root.lyricsLines
        if (!lines || lines.length === 0) return -1
        let low = 0
        let high = lines.length - 1
        let result = -1
        while (low <= high) {
            const mid = (low + high) >> 1
            if (lines[mid].time <= pos) {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }

    function computeStateAt(pos) {
        const lines = root.lyricsLines
        const chronIdx = root.indexAt(pos)
        if (chronIdx < 0 || !lines || lines.length === 0) {
            return {
                chronIdx: -1,
                activeRow: -1,
                focusRow: -1,
                activeChron: [],
                activeRows: [],
                activeRowMap: ({}),
            }
        }

        const activeChronSet = {}
        const maxEndPrefix = root._maxEndPrefix
        if (maxEndPrefix.length === lines.length) {
            for (let j = chronIdx - 1; j >= 0; j--) {
                if (maxEndPrefix[j] <= pos) break
                const lj = lines[j]
                if (!lj.gap && lj.text && lj.text.length > 0 && lj.knownEnd && lj.end > pos) {
                    activeChronSet[j] = true
                }
            }
        } else {
            for (let j = 0; j < chronIdx; j++) {
                const lj = lines[j]
                if (!lj.gap && lj.text && lj.text.length > 0 && lj.knownEnd && lj.end > pos) {
                    activeChronSet[j] = true
                }
            }
        }

        const current = lines[chronIdx]
        const boundedVoice = Boolean((current.hasVoice || current.bg) && current.text && current.text.length > 0 && current.knownEnd)
        if (!boundedVoice || current.end > pos) {
            activeChronSet[chronIdx] = true
        }

        for (let j = chronIdx - 1; j >= 0 && lines[j].time === current.time; j--) {
            const lj = lines[j]
            if (!lj.gap && lj.text && lj.text.length > 0 && !lj.knownEnd) {
                activeChronSet[j] = true
            }
        }

        const heldLead = root._heldLeadForChron[chronIdx] ?? -1
        if (!current.gap && heldLead >= 0) {
            activeChronSet[heldLead] = true
        }

        let focusChron = root._focusForChron[chronIdx] ?? chronIdx
        const start = lines[focusChron].time
        for (let i = focusChron - 1; i >= 0; i--) {
            const li = lines[i]
            if (li.bg || li.time >= start) continue
            if (li.gap || !li.text || li.text.length === 0) break
            if (activeChronSet[i] && li.knownEnd && li.end > pos) {
                focusChron = root._focusForChron[i] ?? i
            }
            break
        }

        const activeChron = []
        const activeRows = []
        const activeRowMap = {}
        const keys = Object.keys(activeChronSet)
        for (let k = 0; k < keys.length; k++) {
            const ci = parseInt(keys[k], 10)
            activeChron.push(ci)
            const r = root._rowForChron[ci] ?? ci
            activeRows.push(r)
            activeRowMap[r] = true
        }
        activeRows.sort((a, b) => a - b)

        return {
            chronIdx: chronIdx,
            activeRow: root._rowForChron[chronIdx] ?? chronIdx,
            focusRow: root._rowForChron[focusChron] ?? focusChron,
            activeChron: activeChron,
            activeRows: activeRows,
            activeRowMap: activeRowMap,
        }
    }

    function _sameIntArray(a, b) {
        if (!a || !b || a.length !== b.length) return false
        for (let i = 0; i < a.length; i++) {
            if (a[i] !== b[i]) return false
        }
        return true
    }

    function update() {
        boundaryTimer.stop()
        root._nextBoundaryPos = -1
        if (!root.active || !root.synced) return
        const pos = root.currentPosition() + root.leadSeconds
        const st = root.computeStateAt(pos)
        const chronChanged = (st.chronIdx !== root.chronActiveIndex)
        const rowsChanged = !root._sameIntArray(st.activeRows, root.activeRows)
        if (rowsChanged) {
            root.activeRowMap = st.activeRowMap
            root.activeRows = st.activeRows
        }
        if (chronChanged) {
            root.chronActiveIndex = st.chronIdx
            root.slots = root.buildSlots(st.chronIdx)
        }
        if (st.activeRow !== root.activeIndex) {
            root.activeIndex = st.activeRow
        }
        if (st.focusRow !== root.focusIndex) {
            root.focusIndex = st.focusRow
        }

        if (!root.playing) return
        const lines = root.lyricsLines
        const chronIdx = st.chronIdx
        let nextBoundary = (chronIdx + 1 < lines.length) ? lines[chronIdx + 1].time : null
        for (let k = 0; k < st.activeChron.length; k++) {
            const ci = st.activeChron[k]
            const l = lines[ci]
            if ((ci !== chronIdx || l.hasVoice || l.bg) && l.knownEnd && l.end > pos) {
                if (nextBoundary === null || l.end < nextBoundary) {
                    nextBoundary = l.end
                }
            }
        }
        if (nextBoundary === null) return
        root._nextBoundaryPos = nextBoundary
        const rate = (root.playbackRate > 0 && isFinite(root.playbackRate)) ? root.playbackRate : 1.0
        const curPos = root.currentPosition()
        const rem = Math.max(0, nextBoundary - root.leadSeconds - curPos)
        const elapsed = Math.max(0, (Date.now() - root._anchorTime) / 1000.0)
        const remCatch = Math.max(0, root._catchUpWindow - elapsed)
        const catchRate = Math.max(0.1, root._catchUpRate * rate)
        const catchDist = remCatch * catchRate
        const delaySec = (rem <= catchDist)
            ? (rem / catchRate)
            : (remCatch + (rem - catchDist) / rate)
        const delayMs = delaySec * 1000.0
        // Keep interval <= 1400 ms so Qt6 always uses Qt::PreciseTimer (CoarseTimer triggers at >= 2000 ms).
        boundaryTimer.interval = delayMs > 1400
            ? Math.min(1400, Math.max(200, Math.floor(delayMs - 200)))
            : Math.max(4, Math.ceil(delayMs))
        boundaryTimer.start()
    }

    function applyParsedPayload(payload) {
        if (Object.prototype.hasOwnProperty.call(payload, "quality")) {
            const q = String(payload.quality ?? "")
            root.currentTrackQuality = q
            root.currentTrackQualityKey = root._loadedTrackKey
            root.trackQualityResolved(root._loadedTrackKey, q)
        }
        const st = payload.status ?? "not_found"
        if (st === "no_info") {
            root.status = "no_info"
            root.isPlain = false
            root.wordSynced = false
            root._resetLyricsState()
            return
        }
        if (st === "instrumental") {
            root.status = "instrumental"
            root.isPlain = false
            root.wordSynced = false
            root._resetLyricsState()
            root._stale = false
            root.trackRevision += 1
            return
        }
        const lines = payload.lines ?? []
        if (st !== "ok" || lines.length === 0) {
            root.status = "not_found"
            root.isPlain = false
            root.wordSynced = false
            root._resetLyricsState()
            return
        }
        const plainMode = payload.synced === false
        root.wordSynced = Boolean(payload.wordSynced)
        root.isPlain = plainMode
        root.lyricsLines = lines
        root._buildDisplayLayout(lines, plainMode)
        root.activeIndex = -1
        root.chronActiveIndex = -1
        root.focusIndex = -1
        root.activeRowMap = ({})
        root.activeRows = []
        root.slots = root.buildSlots(-1)
        root.status = "ok"
        root._stale = false
        root.trackRevision += 1
        if (root.synced) {
            if (root._hasInitialSync) {
                root.update()
            } else if (Date.now() >= root._seekGuardUntil) {
                if (!dbusPosProc.running) root.resync()
                if (root.playing) settleSyncTimer.restart()
            }
        }
    }

    Process {
        id: dbusPosProc
        property int _reqSeq: 0
        property double _reqTime: 0
        property MprisPlayer _reqPlayer: null
        property string _reqTrackKey: ""
        property bool _allowDuringSeekGuard: false
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const txt = this.text
                if (dbusPosProc._reqSeq !== root._dbusReqSeq) return
                if (!root.active || root.activePlayer !== dbusPosProc._reqPlayer) return
                if (root.currentTrackKey() !== dbusPosProc._reqTrackKey) return
                if (!dbusPosProc._allowDuringSeekGuard && Date.now() < root._seekGuardUntil) return

                const titleBlock = txt.match(/string\s+"xesam:title"\s+variant\s+string\s+"((?:\\.|[^"\\])*)"/)
                const curTitle = String(root.activePlayer.trackTitle ?? "")
                if (titleBlock && curTitle.length > 0) {
                    const dbusTitle = titleBlock[1].replace(/\\(["\\])/g, "$1")
                    if (dbusTitle !== curTitle) {
                        if (root._dbusRetryCount < 3) {
                            root._dbusRetryCount += 1
                            retrySyncTimer.restart()
                        }
                        return
                    }
                }

                const statusM = txt.match(/string\s+"PlaybackStatus"\s+variant\s+string\s+"([^"]+)"/)
                const dbusPlaying = statusM ? (statusM[1] === "Playing") : root.playing
                if (dbusPlaying !== root.playing) {
                    if (root._dbusRetryCount < 3) {
                        root._dbusRetryCount += 1
                        retrySyncTimer.restart()
                    }
                    return
                }

                const posM = txt.match(/string\s+"Position"\s+variant\s+(?:int64|uint64)\s+(-?\d+)/)
                if (!posM) return
                const rawSec = parseInt(posM[1], 10) / 1000000.0
                const rateM = txt.match(/string\s+"Rate"\s+variant\s+double\s+([0-9eE.+-]+)/)
                const dbusRate = rateM ? parseFloat(rateM[1]) : (root.activePlayer.rate ?? 1.0)
                const safeRate = (dbusRate > 0 && isFinite(dbusRate)) ? dbusRate : 1.0
                const lenM = txt.match(/string\s+"mpris:length"\s+variant\s+(?:int64|uint64)\s+(-?\d+)/)
                const maxLen = lenM ? Math.max(0, parseInt(lenM[1], 10) / 1000000.0) : -1

                const now = Date.now()
                const rttSec = Math.max(0, Math.min(0.15, (now - dbusPosProc._reqTime) / 1000.0))
                let reported = Math.max(0, rawSec + (dbusPlaying ? rttSec * 0.5 * safeRate : 0))
                if (maxLen > 0) reported = Math.min(maxLen, reported)

                const sinceSwitch = now - root._trackSwitchTime
                const nearOldPos = root._preSwitchPos > 5.0 && (
                    (rawSec > 5.0 && Math.abs(rawSec - root._preSwitchPos) < 8.0)
                    || (maxLen > 0 && rawSec >= maxLen - 5.0 && root._preSwitchPos >= maxLen - 5.0)
                )
                if (root._trackSwitchTime > 0 && sinceSwitch >= 0 && sinceSwitch < 600 && nearOldPos) {
                    if (root._dbusRetryCount < 4) {
                        root._dbusRetryCount += 1
                        retrySyncTimer.restart()
                        return
                    }
                }
                root._trackSwitchTime = 0
                root._preSwitchPos = 0

                root._dbusRetryCount = 0
                root.playbackRate = safeRate
                root._applyAuthoritativePosition(reported, dbusPlaying)
            }
        }
        onExited: (exitCode) => {
            if (exitCode !== 0 && dbusPosProc._reqSeq === root._dbusReqSeq && root.active && !root._hasInitialSync && root.activePlayer) {
                root._snapToPosition(root.activePlayer.position ?? 0)
            }
        }
    }

    Timer {
        id: retrySyncTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (root.active && Date.now() >= root._seekGuardUntil) {
                root._queryDbusPosition(false)
            }
        }
    }

    Timer {
        id: settleSyncTimer
        interval: 450
        repeat: false
        onTriggered: {
            if (root.active && root.playing && Date.now() >= root._seekGuardUntil) {
                root._queryDbusPosition(false)
            }
        }
    }

    Timer {
        id: seekConfirmTimer
        interval: 300
        onTriggered: {
            root._seekGuardUntil = 0
            if (!root.active) return
            root._queryDbusPosition(true)
            if (root.playing) settleSyncTimer.restart()
        }
    }

    Timer {
        id: boundaryTimer
        onTriggered: root.update()
    }

    Timer {
        id: driftTimer
        interval: root.synced ? (root.playing ? 1000 : 1500) : 2000
        repeat: true
        running: root.active && root.activePlayer !== null && (root.synced || root.playing)
        onTriggered: {
            if (Date.now() < root._seekGuardUntil || dbusPosProc.running) return
            root._queryDbusPosition(false)
        }
    }

    Process {
        id: lyricsProc
        property string _capturedKey: ""
        running: false
        stdout: SplitParser {
            onRead: data => {
                const trimmed = data.trim()
                if (!trimmed) return
                const pendingKey = lyricsProc._capturedKey
                const isCurrent = (pendingKey === root.currentTrackKey())

                if (trimmed.startsWith("{")) {
                    try {
                        const payload = JSON.parse(trimmed)
                        if (payload.type === "quality") {
                            const q = String(payload.quality ?? "")
                            if (isCurrent) {
                                root.currentTrackQuality = q
                                root.currentTrackQualityKey = pendingKey
                                root.trackQualityResolved(pendingKey, q)
                            }
                            return
                        }
                        root._cacheLyricsPayload(pendingKey, payload)
                        if (isCurrent) {
                            root._loadedTrackKey = pendingKey
                            root.applyParsedPayload(payload)
                        }
                        return
                    } catch (e) {
                        if (isCurrent) root.status = "not_found"
                        return
                    }
                }

                if (!isCurrent) return

                // Legacy fallback
                if (trimmed === "not_found") { root.status = "not_found"; return }
                if (trimmed === "no_info")   { root.status = "no_info";   return }

                const parts = trimmed.split("§")
                if (parts.length < 3) return
                if (parts[parts.length - 1].trim() !== "ok") return

                let lines = []
                for (let i = 0; i < parts.length - 1; i += 2) {
                    const t = parseFloat(parts[i])
                    const txt = parts[i + 1] || ""
                    if (!isNaN(t)) lines.push({ time: t, end: t + 3.0, text: txt, v2: false, gap: false })
                }

                if (lines.length === 0) { root.status = "not_found"; return }

                root.applyParsedPayload({
                    status: "ok",
                    synced: true,
                    wordSynced: false,
                    lines: lines
                })
            }
        }
        onExited: {
            if (lyricsProc._capturedKey === root._pendingLyricsKey && root._pendingLyricsKey === root.currentTrackKey() && root.status === "loading") {
                root.status = "not_found"
            }
        }
    }

    function restartLyrics(forceRefresh) {
        const inSeekGuard = (Date.now() < root._seekGuardUntil)
        lyricsProc.running = false
        root._resetLyricsState()
        root.wordSynced = false
        root.isPlain = false
        if (!inSeekGuard) {
            settleSyncTimer.stop()
            retrySyncTimer.stop()
            seekConfirmTimer.stop()
            root._seekGuardUntil = 0
            root._dbusReqSeq += 1
            dbusPosProc.running = false
        }

        const p = root.activePlayer
        const title = p?.trackTitle ?? ""
        const artist = p?.trackArtist ?? ""
        const album = String(p?.trackAlbum ?? "")
        const duration = p?.length ?? 0
        const url = root.trackUrlFor(p)
        const isMornye = root.isMornyePlayer(p)
        const key = root.currentTrackKey()
        root._loadedTrackKey = key

        if (!title || !artist) {
            root._pendingLyricsKey = ""
            root.status = "no_info"
            root._stale = false
            if (root.active && !inSeekGuard) {
                root.resync()
                if (root.playing) settleSyncTimer.restart()
            }
            return
        }

        if (forceRefresh === true) {
            if (Object.prototype.hasOwnProperty.call(root._lyricsCache, key)) {
                delete root._lyricsCache[key]
                const idx = root._lyricsCacheOrder.indexOf(key)
                if (idx !== -1) root._lyricsCacheOrder.splice(idx, 1)
            }
        } else if (root.active && Object.prototype.hasOwnProperty.call(root._lyricsCache, key)) {
            root._pendingLyricsKey = key
            root.applyParsedPayload(root._lyricsCache[key])
            return
        }

        if (!root.active) {
            root._pendingLyricsKey = ""
            root.status = "loading"
            root._stale = true
            return
        }

        root._pendingLyricsKey = key
        root.status = "loading"
        root._stale = false
        if (!inSeekGuard) {
            root.resync()
            if (root.playing) settleSyncTimer.restart()
        }
        const cmd = [
            "python3",
            `${Directories.scriptPath}/lyrics/lyrics.py`,
            title, artist, String(Math.floor(duration)),
            "--with-quality"
        ]
        if (album.length > 0) cmd.push("--album", album)
        if (url.length > 0) cmd.push("--url", url)
        if (!isMornye) cmd.push("--no-mornye")
        if (forceRefresh === true) cmd.push("--no-cache")
        lyricsProc._capturedKey = key
        lyricsProc.command = cmd
        lyricsProc.running = true
    }

    Timer {
        id: restartDebounce
        interval: 60
        onTriggered: {
            if (root.active) root.restartLyrics()
        }
    }

    function _handleTrackMetadataChange() {
        if (!root.active) {
            root._dbusReqSeq += 1
            dbusPosProc.running = false
            settleSyncTimer.stop()
            retrySyncTimer.stop()
            root._seekGuardUntil = 0
            const key = root.currentTrackKey()
            if (key === root._loadedTrackKey && (lyricsProc.running || root.status === "ok" || root.status === "instrumental")) {
                return
            }
            boundaryTimer.stop()
            seekConfirmTimer.stop()
            restartDebounce.stop()
            root._stale = true
            root._resetTimelineState()
            root.wordSynced = false
            root.isPlain = false
            root.status = "loading"
            return
        }
        root.notifyTrackReset()
        restartDebounce.restart()
    }

    onActivePlayerChanged: {
        root._trackedActivePlayer = root.activePlayer
        root._trackedActiveTrackId = root._activeTrackId
        root._trackedActiveTrackUrl = root._activeTrackUrl
        root._trackSwitchTime = 0
        root._preSwitchPos = 0
        root.hasPositionSync = false
        root._hasInitialSync = false
        root._anchorPos = 0
        root._clockPlaying = false
        if (root.active) {
            restartDebounce.stop()
            root.restartLyrics()
        } else {
            root._handleTrackMetadataChange()
        }
    }

    Connections {
        target: root.activePlayer
        function onTrackTitleChanged() { root._handleTrackMetadataChange() }
        function onTrackArtistChanged() { root._handleTrackMetadataChange() }
        function onRateChanged() {
            root.playbackRate = root.activePlayer?.rate ?? 1.0
            if (root.active) root.resync()
        }
        function onPositionChanged() {
            if (!root.active || !root.activePlayer) return
            if (String(root.activePlayer.dbusName ?? "").length > 0) return
            if (Date.now() < root._seekGuardUntil) return
            root._applyAuthoritativePosition(root.activePlayer.position ?? 0, root.playing)
        }
    }
}
