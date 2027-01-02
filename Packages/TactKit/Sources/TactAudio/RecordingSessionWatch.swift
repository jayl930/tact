import Foundation
import os

/// The watchdog: looks at the sources once a second, starts one again that gives nothing, and tells what is wrong.
extension RecordingSession {
    func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        timer.setEventHandler { [weak self] in
            self?.check()
        }
        watchdogQueue.sync {
            // System audio that ended while Record still waited for the mic is due to be started again sooner.
            let hasEnded = health[.systemAudio]?.hasEnded == true
            let first: Double = hasEnded ? 1 : waits.firstLook
            timer.schedule(deadline: .now() + first, repeating: 1)
            timer.resume()
            watchdog = timer
        }
    }

    /// A running engine can stop calling back after Bluetooth churn without reporting an error. During a pause
    /// the audio is only thrown away, so a source that stops then is started again too, for both sides to be
    /// there when it goes on. Nothing is told until then.
    private func check() {
        let now = HostClock.now
        let asleep = HostClock.asleep
        let (slept, pause) = pausing.withLock { ($0.settleSleep(at: now, asleep: asleep), $0) }
        guard !stopped.withLock({ $0 }) else {
            return
        }
        if slept {
            onEvent?(.slept)
        }
        if !pause.isPaused {
            checkRoom(at: now)
        }
        fillWhatIsMissing(at: now)
        check(.microphone, micWriter.currentStats, pause, now: now) { [mic, logger] in
            do {
                try mic.restart()
            } catch {
                logger.error("Mic restart failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        checkSystemAudio(pause, now: now)
        if !pause.isPaused, mic.isUsingDefaultInstead(), !warnedDefaultMicrophone {
            warnedDefaultMicrophone = true
            onEvent?(.usingDefaultMicrophone)
        }
    }

    private func checkRoom(at now: Double) {
        let wasQuiet = room.isQuiet
        room.add(loudest(at: now))
        if room.isQuiet != wasQuiet {
            onEvent?(.quiet(room.isQuiet))
        }
    }

    /// A side that gives nothing gets its silence as time passes, also one that the user has stopped. Written in
    /// one go, when it is back or at Stop, the silence of an hour takes seconds.
    private func fillWhatIsMissing(at now: Double) {
        let time = now - SourceHealth.stall
        micWriter.fill(toHostSeconds: time)
        if recordsSystemAudio {
            systemWriter?.fill(toHostSeconds: time)
        }
    }

    private func checkSystemAudio(_ pause: Pause, now: Double) {
        guard let systemWriter, recordsSystemAudio, !systemStoppedByUser else {
            return
        }
        check(.systemAudio, systemWriter.currentStats, pause, now: now, restart: restartSystemAudio)
    }

    private func check(_ source: Source, _ stats: TrackWriter.Stats, _ pause: Pause, now: Double, restart: () -> Void) {
        let since = max(startHost, pause.resumedAt)
        if !pause.isPaused {
            for event in sound[source, default: SoundHealth(source)].step(stats, since: since, at: now) {
                onEvent?(event)
            }
        }
        let lastAudio = max(stats.lastChunkHostSeconds ?? 0, since)
        switch health[source, default: SourceHealth()].step(lastAudio: lastAudio, isPaused: pause.isPaused, at: now) {
        case .fine:
            if !pause.isPaused {
                reportIfBack(source, stats)
            }
        case .wait:
            break
        case .restart(let isLost):
            if isLost {
                report(lost: source)
            }
            let restarts = health[source]?.restarts ?? 0
            logger.warning("No audio from \(source == .microphone ? "microphone" : "system", privacy: .public); restart \(restarts)")
            restart()
            health[source]?.restarted(at: HostClock.now)
        }
    }

    /// After a pause nothing is overdue yet, so it takes audio that came after the report.
    private func reportIfBack(_ source: Source, _ stats: TrackWriter.Stats) {
        let isBack = if let lost = lostAt[source] {
            (stats.lastChunkHostSeconds ?? 0) > lost
        } else if let silent = sound[source]?.silentAt {
            (stats.lastLoudHostSeconds ?? 0) > silent
        } else {
            false
        }
        guard isBack else {
            return
        }
        lostAt[source] = nil
        sound[source]?.silentAt = nil
        onEvent?(.sourceBack(source))
    }

    private func report(lost source: Source) {
        lostAt[source] = HostClock.now
        let nothingLeft = switch source {
        case .microphone: !recordsSystemAudio || systemStoppedByUser || health[.systemAudio]?.isLost == true
        case .systemAudio: health[.microphone]?.isLost == true
        }
        onEvent?(.sourceLost(source, nothingLeft: nothingLeft))
    }

    /// System audio said that it ended, so there is no stall to wait for. Ended by anything but the user, it is
    /// started again at once; if that doesn't help, the next checks go on from there.
    func systemAudioStopped(byUser: Bool) {
        watchdogQueue.async { [weak self] in
            guard let self, recordsSystemAudio, !systemStoppedByUser, !stopped.withLock({ $0 }) else {
                return
            }
            if byUser {
                systemStoppedByUser = true
                report(lost: .systemAudio)
                return
            }
            let now = HostClock.now
            health[.systemAudio, default: SourceHealth()].ended(at: now)
            checkSystemAudio(pausing.withLock { $0 }, now: now)
            // The first look may be seconds away yet, and the next try is due before. It did start, so looking
            // sooner counts no try against a start that is still on its way.
            watchdog?.schedule(deadline: .now() + 1, repeating: 1)
        }
    }
}
