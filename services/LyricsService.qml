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
        while (order.length > 12) {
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
            if (root._stale || key !== root._loadedTrackKey) {
                root.restartLyrics()
            } else {
                if (root.synced) root.update()
                root.resync()
            }
        }
    }

    function release() {
        if (root.consumerCount > 0) root.consumerCount -= 1
        if (root.consumerCount === 0) {
            boundaryTimer.stop()
            readPositionTimer.stop()
            seekConfirmTimer.stop()
            restartDebounce.stop()
            lyricsProc.running = false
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

    property real basePosition: 0
    property real baseTime: Date.now()
    property real _anchorPos: 0
    property real _anchorTime: Date.now()
    property real _catchUpRate: 1.0
    property bool _hasInitialSync: false
    property bool _inResync: false

    function currentPosition() {
        if (!root.playing) return root._anchorPos
        const elapsed = Math.max(0, (Date.now() - root._anchorTime) / 1000.0)
        const paced = Math.min(elapsed, 2.0)
        const rate = (root.playbackRate > 0 && isFinite(root.playbackRate)) ? root.playbackRate : 1.0
        return root._anchorPos + (elapsed + paced * (root._catchUpRate - 1.0)) * rate
    }

    function _snapToPosition(posSeconds) {
        const clamped = Math.max(0, posSeconds)
        const now = Date.now()
        root._anchorPos = clamped
        root._anchorTime = now
        root._catchUpRate = 1.0
        root._hasInitialSync = true
        root.basePosition = clamped
        root.baseTime = now
        root.update()
        if (!root.hasPositionSync) root.hasPositionSync = true
    }

    function resync() {
        if (!root.active || !root.activePlayer) return
        root._inResync = true
        try {
            root.activePlayer.positionChanged()
        } finally {
            root._inResync = false
        }
        readPositionTimer.restart()
    }

    function scheduleResync() {
        if (root.active) seekConfirmTimer.restart()
    }

    function notifySeek(targetSeconds) {
        root._snapToPosition(targetSeconds)
        if (root.active) seekConfirmTimer.restart()
    }

    function _resetTimelineState() {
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
        root.hasPositionSync = false
        root._hasInitialSync = false
        root._catchUpRate = 1.0
        root.slots = ["", "", "", "", "", "", ""]
    }

    function _buildDisplayLayout(lines, isPlainMode) {
        if (!lines || lines.length === 0) {
            root.displayLines = []
            root._rowForChron = []
            root._focusForChron = []
            root._heldLeadForChron = []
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

        root.displayLines = out
        root._rowForChron = rowForChron
        root._focusForChron = focusForChron
        root._heldLeadForChron = heldLeadForChron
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
        for (let j = 0; j < chronIdx; j++) {
            const lj = lines[j]
            if (!lj.gap && lj.text && lj.text.length > 0 && lj.knownEnd && lj.end > pos) {
                activeChronSet[j] = true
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
        const rate = (root.playbackRate > 0 && isFinite(root.playbackRate)) ? root.playbackRate : 1.0
        const delay = ((nextBoundary - root.leadSeconds - root.currentPosition()) * 1000.0) / rate
        boundaryTimer.interval = Math.max(16, Math.ceil(delay))
        boundaryTimer.start()
    }

    function applyParsedPayload(payload) {
        const st = payload.status ?? "not_found"
        if (st === "no_info") {
            root.status = "no_info"
            root.isPlain = false
            root.wordSynced = false
            root._resetTimelineState()
            return
        }
        if (st === "instrumental") {
            root.status = "instrumental"
            root.isPlain = false
            root.wordSynced = false
            root._resetTimelineState()
            root._stale = false
            root.trackRevision += 1
            return
        }
        const lines = payload.lines ?? []
        if (st !== "ok" || lines.length === 0) {
            root.status = "not_found"
            root.isPlain = false
            root.wordSynced = false
            root._resetTimelineState()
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
        root._hasInitialSync = false
        root.hasPositionSync = false
        root._catchUpRate = 1.0
        root.slots = root.buildSlots(-1)
        root.status = "ok"
        root._stale = false
        root.trackRevision += 1
        if (root.synced) root.resync()
    }

    Timer {
        id: readPositionTimer
        interval: 80
        onTriggered: {
            if (!root.active) return
            const reported = root.activePlayer?.position ?? 0
            const predicted = root.currentPosition()
            const drift = reported - predicted
            const now = Date.now()
            root.playbackRate = root.activePlayer?.rate ?? 1.0
            // Mornye's smooth catch-up pace: adjust clock speed smoothly over 2s
            // instead of hard-jumping forward/backward mid-line on periodic drift syncs.
            if (root.playing && root._hasInitialSync && drift > -0.35 && drift < 0.75) {
                root._anchorPos = predicted
                root._anchorTime = now
                root._catchUpRate = Math.max(0.75, Math.min(1.28, 1.0 + drift / 2.0))
                root.update()
                if (!root.hasPositionSync && root._hasInitialSync) {
                    root.hasPositionSync = true
                }
            } else {
                root._snapToPosition(reported)
            }
        }
    }

    Timer {
        id: seekConfirmTimer
        interval: 250
        onTriggered: root.resync()
    }

    Timer {
        id: boundaryTimer
        onTriggered: root.update()
    }

    Timer {
        id: driftTimer
        interval: 8000
        repeat: true
        running: root.active && root.synced && root.playing
        onTriggered: root.resync()
    }

    Process {
        id: lyricsProc
        running: false
        stdout: SplitParser {
            onRead: data => {
                const trimmed = data.trim()
                if (!trimmed) return

                if (trimmed.startsWith("{")) {
                    try {
                        const payload = JSON.parse(trimmed)
                        root._cacheLyricsPayload(root._pendingLyricsKey, payload)
                        root.applyParsedPayload(payload)
                        return
                    } catch (e) {
                        root.status = "not_found"
                        return
                    }
                }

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
    }

    function restartLyrics(forceRefresh) {
        lyricsProc.running = false
        boundaryTimer.stop()
        readPositionTimer.stop()
        seekConfirmTimer.stop()
        root._resetTimelineState()
        root.wordSynced = false
        root.isPlain = false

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
        const cmd = [
            "python3",
            `${Directories.scriptPath}/lyrics/lyrics.py`,
            title, artist, String(Math.floor(duration))
        ]
        if (album.length > 0) cmd.push("--album", album)
        if (url.length > 0) cmd.push("--url", url)
        if (!isMornye) cmd.push("--no-mornye")
        if (forceRefresh === true) cmd.push("--no-cache")
        lyricsProc.command = cmd
        lyricsProc.running = true
    }

    Timer {
        id: restartDebounce
        interval: 150
        onTriggered: {
            if (root.active) root.restartLyrics()
        }
    }

    function _handleTrackMetadataChange() {
        if (!root.active) {
            lyricsProc.running = false
            boundaryTimer.stop()
            readPositionTimer.stop()
            seekConfirmTimer.stop()
            restartDebounce.stop()
            root._stale = true
            root._resetTimelineState()
            root.wordSynced = false
            root.isPlain = false
            root.status = "loading"
            return
        }
        restartDebounce.restart()
    }

    onActivePlayerChanged: _handleTrackMetadataChange()

    Connections {
        target: root.activePlayer
        function onTrackTitleChanged() { root._handleTrackMetadataChange() }
        function onTrackArtistChanged() { root._handleTrackMetadataChange() }
        function onPlaybackStateChanged() {
            root._hasInitialSync = false
            root.hasPositionSync = false
            root._catchUpRate = 1.0
            if (root.active) root.resync()
        }
        function onRateChanged() {
            root.playbackRate = root.activePlayer?.rate ?? 1.0
            if (root.active) root.resync()
        }
        function onPositionChanged() {
            if (root._inResync || !root.active || !root.activePlayer) return
            const reported = root.activePlayer.position ?? 0
            const predicted = root.currentPosition()
            const drift = reported - predicted
            if (!root._hasInitialSync || drift <= -0.35 || drift >= 0.75) {
                root._snapToPosition(reported)
            }
        }
    }
}
