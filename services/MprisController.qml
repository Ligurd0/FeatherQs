pragma Singleton
pragma ComponentBehavior: Bound

// From https://git.outfoxxed.me/outfoxxed/nixnew
// It does not have a license, but the author is okay with redistribution.

import QtQml.Models
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import qs.modules.common

/**
 * A service that provides easy access to the active Mpris player.
 */
Singleton {
	id: root;
	readonly property double _initTime: Date.now();
	readonly property int _fadeOutMs: 240;
	readonly property int _fadeInMs: 280;
	readonly property int _restoreDelayMs: 120;
	property var _recentPauseSent: ({});
	property var _activeFades: ({});
	property var _pendingRestores: ({});
	property var _savedVolumes: ({});
	property int playbackIntentRev: 0;
	property var _pausingUntil: ({});
	property var _startingUntil: ({});
	property list<MprisPlayer> players: Mpris.players.values.filter(player => isRealPlayer(player));
	property MprisPlayer trackedPlayer: null;

	readonly property string preferredPlayerName: Config.options.bar.media.preferredPlayer.trim().toLowerCase();
	readonly property MprisPlayer preferredPlayer: {
		if (preferredPlayerName.length === 0) return null;
		const _ = root.players.length;
		for (const p of root.players) {
			if ((p.identity ?? "").toLowerCase().includes(preferredPlayerName) ||
				(p.desktopEntry ?? "").toLowerCase().includes(preferredPlayerName))
				return p;
		}
		return null;
	}

	property MprisPlayer manualPlayer: null;
	readonly property MprisPlayer _validManualPlayer: (manualPlayer && root.players.indexOf(manualPlayer) !== -1) ? manualPlayer : null;
	readonly property MprisPlayer _validTrackedPlayer: (trackedPlayer && root.players.indexOf(trackedPlayer) !== -1) ? trackedPlayer : null;
	property MprisPlayer activePlayer: _validManualPlayer ?? preferredPlayer ?? _validTrackedPlayer ?? root.players[0] ?? null;

	onPlayersChanged: {
		if (root.manualPlayer && root.players.indexOf(root.manualPlayer) === -1) {
			root.manualPlayer = null;
		}
		if (root.trackedPlayer && root.players.indexOf(root.trackedPlayer) === -1) {
			root.trackedPlayer = root.players.find(p => p.isPlaying) ?? root.players[0] ?? null;
		}
	}

	onPreferredPlayerChanged: {
		if (root.preferredPlayer && root.manualPlayer !== null) {
			Qt.callLater(() => {
				if (root.preferredPlayer) root.manualPlayer = null;
			});
		}
	}
	signal trackChanged(reverse: bool);

	property bool __reverse: false;

	property var activeTrack;

	readonly property bool hasActivePlasmaIntegration: Mpris.players.values.some(
		p => p.dbusName?.startsWith('org.mpris.MediaPlayer2.plasma-browser-integration')
	)
	function isRealPlayer(player) {
		if (!player) return false;
		const bus = String(player.dbusName ?? "");
		// playerctld is an aggregator proxy that mirrors other buses and retains stale tracks after a player exits
		if (bus.startsWith('org.mpris.MediaPlayer2.playerctld')) {
			return false;
		}
		if (!Config.options.media.filterDuplicatePlayers) {
			return true;
		}
		return (
			// Remove native browser buses only if plasma-browser-integration is actually active on D-Bus
			!(hasActivePlasmaIntegration && bus.startsWith('org.mpris.MediaPlayer2.firefox')) &&
			!(hasActivePlasmaIntegration && bus.startsWith('org.mpris.MediaPlayer2.chromium')) &&
			// Non-instance mpd bus
			!(bus.endsWith('.mpd') && !bus.endsWith('MediaPlayer2.mpd'))
		);
	}

	function _isBrowserMirrorPair(a, b) {
		const busA = String(a?.dbusName ?? "");
		const busB = String(b?.dbusName ?? "");
		const aPlasma = busA.startsWith('org.mpris.MediaPlayer2.plasma-browser-integration');
		const bPlasma = busB.startsWith('org.mpris.MediaPlayer2.plasma-browser-integration');
		if (aPlasma === bPlasma) return false;
		const otherBus = aPlasma ? busB : busA;
		return otherBus.startsWith('org.mpris.MediaPlayer2.firefox')
			|| otherBus.startsWith('org.mpris.MediaPlayer2.chromium')
			|| otherBus.startsWith('org.mpris.MediaPlayer2.chrome');
	}

	function _playerKey(player) {
		if (!player) return "";
		return String(player.dbusName ?? "") || String(player.uniqueId ?? "");
	}

	function _canFadeVolume(player) {
		return Boolean(player && player.volumeSupported && player.canControl);
	}

	function _validVolume(v) {
		const n = Number(v);
		return (Number.isFinite(n) && n >= 0 && n <= 2.0) ? n : -1;
	}

	function _syncFadeTimer() {
		const hasWork = Object.keys(root._activeFades).length > 0
			|| Object.keys(root._pendingRestores).length > 0;
		if (fadeTimer.running !== hasWork) {
			fadeTimer.running = hasWork;
		}
	}

	function _bumpPlaybackIntent() {
		root.playbackIntentRev += 1;
	}

	function _scheduleIntentCleanup() {
		const hasKeys = Object.keys(root._pausingUntil).length > 0
			|| Object.keys(root._startingUntil).length > 0;
		if (hasKeys) {
			intentCleanupTimer.restart();
		} else {
			intentCleanupTimer.stop();
		}
	}

	function isPlayerStopping(player) {
		const _rev = root.playbackIntentRev;
		const key = root._playerKey(player);
		if (!key) return false;
		if (root._activeFades[key]?.mode === "out") return true;
		if (key in root._pendingRestores) return true;
		return (root._pausingUntil[key] ?? 0) > Date.now();
	}

	function isPlayerStarting(player) {
		const _rev = root.playbackIntentRev;
		const key = root._playerKey(player);
		if (!key) return false;
		if (root._activeFades[key]?.mode === "in") return true;
		return (root._startingUntil[key] ?? 0) > Date.now();
	}

	function _cleanupPlayerState(player) {
		const key = root._playerKey(player);
		if (!key) return;
		delete root._activeFades[key];
		delete root._pendingRestores[key];
		delete root._savedVolumes[key];
		delete root._recentPauseSent[key];
		delete root._pausingUntil[key];
		delete root._startingUntil[key];
		root._syncFadeTimer();
		root._bumpPlaybackIntent();
		root._scheduleIntentCleanup();
	}

	function _otherPlayingRealPlayers(activeSource) {
		if (!activeSource) return [];
		const activeBus = String(activeSource.dbusName ?? "");
		const list = [];
		for (const other of root.players) {
			if (!other || other === activeSource) continue;
			const bus = String(other.dbusName ?? "");
			if (bus.startsWith('org.mpris.MediaPlayer2.playerctld')) continue;
			if (bus.length > 0 && bus === activeBus) continue;
			if (root._isBrowserMirrorPair(activeSource, other)) continue;
			if (!other.isPlaying) continue;
			list.push(other);
		}
		return list;
	}

	function _pausePlayerNow(player, now) {
		if (!player) return;
		if (player.canPause) {
			player.pause();
		} else if (player.canTogglePlaying) {
			const key = root._playerKey(player);
			if ((now - (root._recentPauseSent[key] ?? 0)) > 1000) {
				root._recentPauseSent[key] = now;
				player.togglePlaying();
			}
		}
	}

	function _startFadeOut(player, now) {
		const key = root._playerKey(player);
		if (!key) {
			root._pausePlayerNow(player, now);
			return;
		}
		if (root._activeFades[key]?.mode === "out") return;
		delete root._pendingRestores[key];
		delete root._startingUntil[key];
		root._pausingUntil[key] = now + 700;
		if (!root._canFadeVolume(player)) {
			delete root._activeFades[key];
			delete root._savedVolumes[key];
			root._pausePlayerNow(player, now);
			root._syncFadeTimer();
			root._bumpPlaybackIntent();
			root._scheduleIntentCleanup();
			return;
		}
		const curVol = root._validVolume(player.volume);
		const origVol = (key in root._savedVolumes) ? root._savedVolumes[key] : curVol;
		if (origVol <= 0.01 || curVol <= 0.01) {
			delete root._activeFades[key];
			root._pausePlayerNow(player, now);
			if (origVol > 0.01) {
				root._pendingRestores[key] = {
					player: player,
					volume: origVol,
					restoreAt: now + root._restoreDelayMs
				};
			} else {
				delete root._savedVolumes[key];
			}
			root._syncFadeTimer();
			root._bumpPlaybackIntent();
			root._scheduleIntentCleanup();
			return;
		}
		root._savedVolumes[key] = origVol;
		root._activeFades[key] = {
			player: player,
			mode: "out",
			startVol: curVol,
			targetVol: 0.0,
			restoreVol: origVol,
			startTime: now,
			duration: root._fadeOutMs
		};
		root._syncFadeTimer();
		root._bumpPlaybackIntent();
		root._scheduleIntentCleanup();
	}

	function _startFadeIn(player, fromZero, now) {
		const key = root._playerKey(player);
		if (!key || !root._canFadeVolume(player)) return;
		if (root._activeFades[key]?.mode === "in") return;
		delete root._pendingRestores[key];
		delete root._pausingUntil[key];
		root._startingUntil[key] = now + 700;
		const curVol = root._validVolume(player.volume);
		const targetVol = (key in root._savedVolumes) ? root._savedVolumes[key] : curVol;
		if (targetVol <= 0.01) {
			delete root._savedVolumes[key];
			root._bumpPlaybackIntent();
			root._scheduleIntentCleanup();
			return;
		}
		root._savedVolumes[key] = targetVol;
		const startVol = fromZero
			? 0.0
			: ((key in root._activeFades) ? Math.max(0.0, curVol) : Math.min(curVol, targetVol * 0.15));
		player.volume = startVol;
		root._activeFades[key] = {
			player: player,
			mode: "in",
			startVol: startVol,
			targetVol: targetVol,
			restoreVol: targetVol,
			startTime: now,
			duration: fromZero ? root._fadeInMs : root._fadeOutMs
		};
		root._syncFadeTimer();
		root._bumpPlaybackIntent();
		root._scheduleIntentCleanup();
	}

	function pauseOtherPlayers(activeSource) {
		const others = root._otherPlayingRealPlayers(activeSource);
		if (others.length === 0) return false;
		const now = Date.now();
		for (const other of others) {
			root._startFadeOut(other, now);
		}
		return true;
	}

	Timer {
		id: intentCleanupTimer
		interval: 720
		repeat: false
		onTriggered: {
			const now = Date.now();
			let changed = false;
			for (const key of Object.keys(root._pausingUntil)) {
				if ((root._pausingUntil[key] ?? 0) <= now) {
					delete root._pausingUntil[key];
					changed = true;
				}
			}
			for (const key of Object.keys(root._startingUntil)) {
				if ((root._startingUntil[key] ?? 0) <= now) {
					delete root._startingUntil[key];
					changed = true;
				}
			}
			if (changed) root._bumpPlaybackIntent();
			root._scheduleIntentCleanup();
		}
	}

	Timer {
		id: fadeTimer
		interval: 20
		repeat: true
		running: false
		onTriggered: {
			const now = Date.now();
			let intentChanged = false;
			const fadeKeys = Object.keys(root._activeFades);
			for (const key of fadeKeys) {
				const f = root._activeFades[key];
				if (!f || !f.player || root.players.indexOf(f.player) === -1) {
					delete root._activeFades[key];
					delete root._savedVolumes[key];
					intentChanged = true;
					continue;
				}
				const p = Math.min(1.0, Math.max(0.0, (now - f.startTime) / f.duration));
				const eased = (f.mode === "out")
					? (f.startVol * Math.cos(p * Math.PI * 0.5))
					: (f.startVol + (f.targetVol - f.startVol) * Math.sin(p * Math.PI * 0.5));
				const vol = Math.max(0.0, Math.min(2.0, eased));
				if (root._canFadeVolume(f.player)) {
					f.player.volume = Math.round(vol * 1000) / 1000;
				}
				if (p >= 1.0) {
					delete root._activeFades[key];
					intentChanged = true;
					if (f.mode === "out") {
						root._pausePlayerNow(f.player, now);
						root._pendingRestores[key] = {
							player: f.player,
							volume: f.restoreVol,
							restoreAt: now + root._restoreDelayMs
						};
					} else {
						if (root._canFadeVolume(f.player)) {
							f.player.volume = f.targetVol;
						}
						delete root._savedVolumes[key];
					}
				}
			}

			const restoreKeys = Object.keys(root._pendingRestores);
			for (const key of restoreKeys) {
				const r = root._pendingRestores[key];
				if (!r || !r.player || root.players.indexOf(r.player) === -1) {
					delete root._pendingRestores[key];
					delete root._savedVolumes[key];
					intentChanged = true;
					continue;
				}
				if (now >= r.restoreAt) {
					if (!r.player.isPlaying && root._canFadeVolume(r.player)) {
						r.player.volume = r.volume;
					}
					delete root._pendingRestores[key];
					delete root._savedVolumes[key];
					intentChanged = true;
				}
			}

			if (intentChanged) root._bumpPlaybackIntent();
			root._syncFadeTimer();
		}
	}

	// Original stuff from fox below
	Instantiator {
		model: Mpris.players;

		Connections {
			required property MprisPlayer modelData;
			target: modelData;
			property bool wasPlaying: modelData ? modelData.isPlaying : false;

			Component.onCompleted: {
				if (!root.isRealPlayer(modelData)) return;
				if (root.trackedPlayer == null || !root.isRealPlayer(root.trackedPlayer) || modelData.isPlaying) {
					root.trackedPlayer = modelData;
				}
				if (modelData.isPlaying && (Date.now() - root._initTime) > 2000) {
					if (root.pauseOtherPlayers(modelData)) {
						root._startFadeIn(modelData, false, Date.now());
					}
				}
			}

			Component.onDestruction: {
				root._cleanupPlayerState(modelData);
				if (root.manualPlayer === modelData) {
					root.manualPlayer = null;
				}
				if (root.trackedPlayer === modelData) {
					root.trackedPlayer = null;
				}
				if (root.trackedPlayer == null || !root.trackedPlayer.isPlaying || !root.isRealPlayer(root.trackedPlayer)) {
					let nextTracked = null;
					for (const player of root.players) {
						if (player === modelData) continue;
						if (player.isPlaying) {
							nextTracked = player;
							break;
						}
					}
					if (nextTracked == null) {
						for (const player of root.players) {
							if (player === modelData) continue;
							nextTracked = player;
							break;
						}
					}
					root.trackedPlayer = nextTracked;
				}
			}

			function onPlaybackStateChanged() {
				if (!root.isRealPlayer(modelData)) return;
				const nowPlaying = modelData.isPlaying;
				const justStartedPlaying = nowPlaying && !wasPlaying;
				wasPlaying = nowPlaying;
				const key = root._playerKey(modelData);
				const now = Date.now();

				if (nowPlaying && key) {
					delete root._startingUntil[key];
				}
				if (justStartedPlaying) {
					if (key) delete root._pausingUntil[key];
					root.trackedPlayer = modelData;
					if (root.manualPlayer !== null && root.manualPlayer !== modelData) {
						root.manualPlayer = null;
					}
					const hadOthers = root.pauseOtherPlayers(modelData);
					if (hadOthers) {
						root._startFadeIn(modelData, false, now);
					} else if (key in root._pendingRestores) {
						const r = root._pendingRestores[key];
						if (root._canFadeVolume(modelData)) {
							modelData.volume = r.volume;
						}
						delete root._pendingRestores[key];
						delete root._savedVolumes[key];
						root._syncFadeTimer();
					}
				} else if (!nowPlaying) {
					if (key) {
						delete root._pausingUntil[key];
						delete root._startingUntil[key];
					}
					if (root._activeFades[key]?.mode === "out") {
						const f = root._activeFades[key];
						delete root._activeFades[key];
						root._pendingRestores[key] = {
							player: modelData,
							volume: f.restoreVol,
							restoreAt: now + root._restoreDelayMs
						};
						root._syncFadeTimer();
					} else if (root._activeFades[key]?.mode === "in") {
						if (root._canFadeVolume(modelData)) {
							modelData.volume = root._activeFades[key].targetVol;
						}
						delete root._activeFades[key];
						delete root._savedVolumes[key];
						root._syncFadeTimer();
					}
				} else if (nowPlaying && (root.trackedPlayer == null || !root.isRealPlayer(root.trackedPlayer))) {
					root.trackedPlayer = modelData;
				}
				root._bumpPlaybackIntent();
				root._scheduleIntentCleanup();
			}
		}
	}

	Connections {
		target: activePlayer

		function onPostTrackChanged() {
			root.updateTrack();
		}

		function onTrackArtUrlChanged() {
			if (root.activePlayer?.uniqueId == root.activeTrack?.uniqueId && root.activePlayer?.trackArtUrl != root.activeTrack?.artUrl) {
				// cantata likes to send cover updates *BEFORE* updating the track info.
				// as such, art url changes shouldn't be able to break the reverse animation
				const r = root.__reverse;
				root.updateTrack();
				root.__reverse = r;
			}
		}
	}

	onActivePlayerChanged: this.updateTrack();

	function updateTrack() {
		//console.log(`update: ${this.activePlayer?.trackTitle ?? ""} : ${this.activePlayer?.trackArtists}`)
		this.activeTrack = {
			uniqueId: this.activePlayer?.uniqueId ?? 0,
			artUrl: this.activePlayer?.trackArtUrl ?? "",
			title: this.activePlayer?.trackTitle || Translation.tr("Unknown Title"),
			artist: this.activePlayer?.trackArtist || Translation.tr("Unknown Artist"),
			album: this.activePlayer?.trackAlbum || Translation.tr("Unknown Album"),
		};

		this.trackChanged(__reverse);
		this.__reverse = false;
	}

	property bool isPlaying: this.activePlayer && this.activePlayer.isPlaying;
	property bool canTogglePlaying: this.activePlayer?.canTogglePlaying ?? false;
	function togglePlayer(player: MprisPlayer) {
		if (!player || !(player.canTogglePlaying ?? true)) return;
		const key = root._playerKey(player);
		const now = Date.now();
		if (!player.isPlaying) {
			if (key) {
				delete root._pausingUntil[key];
				root._startingUntil[key] = now + 700;
			}
			if (root._otherPlayingRealPlayers(player).length > 0) {
				root._startFadeIn(player, true, now);
				player.togglePlaying();
				root.pauseOtherPlayers(player);
			} else {
				if (key in root._pendingRestores) {
					if (root._canFadeVolume(player)) {
						player.volume = root._pendingRestores[key].volume;
					}
					delete root._pendingRestores[key];
					delete root._savedVolumes[key];
					root._syncFadeTimer();
				}
				player.togglePlaying();
			}
			root._bumpPlaybackIntent();
			root._scheduleIntentCleanup();
		} else {
			if (key) {
				delete root._startingUntil[key];
				root._pausingUntil[key] = now + 700;
			}
			if (root._activeFades[key]?.mode === "in") {
				if (root._canFadeVolume(player)) {
					player.volume = root._activeFades[key].targetVol;
				}
				delete root._activeFades[key];
				delete root._savedVolumes[key];
				root._syncFadeTimer();
			}
			player.togglePlaying();
			root._bumpPlaybackIntent();
			root._scheduleIntentCleanup();
		}
	}

	function togglePlaying() {
		if (this.canTogglePlaying) root.togglePlayer(this.activePlayer);
	}

	property bool canGoPrevious: this.activePlayer?.canGoPrevious ?? false;
	function previous() {
		if (this.canGoPrevious) {
			this.__reverse = true;
			this.activePlayer.previous();
		}
	}

	property bool canGoNext: this.activePlayer?.canGoNext ?? false;
	function next() {
		if (this.canGoNext) {
			this.__reverse = false;
			this.activePlayer.next();
		}
	}

	property bool canChangeVolume: this.activePlayer && this.activePlayer.volumeSupported && this.activePlayer.canControl;

	property bool loopSupported: this.activePlayer && this.activePlayer.loopSupported && this.activePlayer.canControl;
	property var loopState: this.activePlayer?.loopState ?? MprisLoopState.None;
	function setLoopState(loopState: var) {
		if (this.loopSupported) {
			this.activePlayer.loopState = loopState;
		}
	}

	property bool shuffleSupported: this.activePlayer && this.activePlayer.shuffleSupported && this.activePlayer.canControl;
	property bool hasShuffle: this.activePlayer?.shuffle ?? false;
	function setShuffle(shuffle: bool) {
		if (this.shuffleSupported) {
			this.activePlayer.shuffle = shuffle;
		}
	}

	function setActivePlayer(player: MprisPlayer) {
		const targetPlayer = player ?? root.players[0] ?? null;
		console.log(`[Mpris] Active player ${targetPlayer} << ${activePlayer}`)

		if (targetPlayer && this.activePlayer) {
			this.__reverse = root.players.indexOf(targetPlayer) < root.players.indexOf(this.activePlayer);
		} else {
			// always animate forward if going to null
			this.__reverse = false;
		}

		this.trackedPlayer = targetPlayer;
	}

	IpcHandler {
		target: "mpris"

		function pauseAll(): void {
			for (const player of root.players) {
				if (player.canPause) player.pause();
			}
		}

		function playPause(): void { root.togglePlaying(); }
		function previous(): void { root.previous(); }
		function next(): void { root.next(); }
	}
}