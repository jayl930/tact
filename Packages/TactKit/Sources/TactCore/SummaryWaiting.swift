import Foundation
import TactEngineKit

/// Summaries that are asked for without the button: the rule a recording follows, and the ones that wait for
/// what it names, for their plugin, for the network, or for Ollama to run.
extension Summarizer {
    // MARK: Rules

    func meeting(of recording: Recording) -> Meeting? {
        recording.meetingID.flatMap { id in library.meetings.first { $0.id == id } }
    }

    /// The rule a recording follows: its meeting's, or the one for recordings without a meeting. The
    /// plugin a meeting leaves to Settings is filled in from there.
    public func rule(for recording: Recording) -> SummaryRule {
        let standard = defaultRule()
        guard let meeting = meeting(of: recording) else {
            return standard
        }
        var rule = meeting.summaryRule ?? SummaryRule()
        // A plugin that was deleted since is no choice any more.
        if !library.plugins.contains(where: { $0.id == rule.pluginID }) {
            rule.pluginID = standard.pluginID
        }
        return rule
    }

    /// The plugin its rule names, if that passed its test and is on. A meeting's own plugin that is off
    /// is never replaced by another one: that would send the meeting where it wasn't meant to go.
    public func plugin(for recording: Recording) -> Plugin? {
        plugin(for: recording, where: \.isReady)
    }

    private func plugin(for recording: Recording, where canBeAsked: (Plugin) -> Bool) -> Plugin? {
        if let chosen = meeting(of: recording)?.summaryRule?.pluginID, let plugin = library.plugins.first(where: { $0.id == chosen }) {
            return canBeAsked(plugin) ? plugin : nil
        }
        let plugins = library.plugins.filter(canBeAsked)
        return plugins.first { $0.id == defaultRule().pluginID } ?? plugins.first
    }

    /// What a recording still lacks before "when ready" asks for its summary.
    public func needs(of recording: Recording) -> [SummaryNeed] {
        SummaryNeed.needs(of: recording, wait: rule(for: recording).wait, names: library.names)
    }

    /// A recording got its first transcript: from now on its rule may ask for the summary. Nothing
    /// starts to wait while plugins are off or no plugin could be asked, so switching plugins on later
    /// never sends old meetings anywhere.
    public func transcribed(_ id: Recording.ID) {
        guard isEnabled(), let recording = library.recording(id), recording.summary == nil,
              let result = recording.result, Transcript.hasSpeech(result),
              rule(for: recording).auto != .manual, plugin(for: recording) != nil else {
            return
        }
        try? library.update(id) { $0.summaryWaiting = true }
        check(id)
    }

    /// Asks for the summary of a recording that waits for it, once nothing it waits for is missing.
    /// Each recording is asked about once, or again at launch if Tact quit before the answer: making it
    /// again is up to the user.
    public func check(_ id: Recording.ID) {
        if hasNewTranscript(id) {
            forgetAnswer(of: id)
        }
        saveAnswers()
        look(at: id)
    }

    /// Whether this is heard right after a new transcript was saved: what was made, or is being made, is a summary
    /// of the one before.
    private func hasNewTranscript(_ id: Recording.ID) -> Bool {
        isTranscribing(id) && library.recordings.first { $0.id == id }?.status == .done
    }

    private func look(at id: Recording.ID) {
        guard let recording = library.recording(id) else {
            return
        }
        if running[id] != nil, hasNewTranscript(id) {
            startOver(recording)
            return
        }
        // One that was answered only has to be saved.
        guard recording.summaryWaiting == true, unsaved[id] == nil else {
            return
        }
        let rule = rule(for: recording)
        // Transcribed again and silent after all: there is nothing to send. Without a plugin that is switched
        // on it ends too, so switching one on later sends no old meetings. One that only has to pass its test
        // again is waited for.
        guard recording.summary == nil, let result = recording.result, Transcript.hasSpeech(result),
              rule.auto != .manual, plugin(for: recording, where: \.isOn) != nil else {
            stopWaiting(id)
            return
        }
        guard isEnabled(), running[id] == nil, let plugin = plugin(for: recording) else {
            return
        }
        if rule.auto == .whenReady, !needs(of: recording).isEmpty {
            return
        }
        // It would fail as before. Another plugin that the rule names by now may not.
        guard held[id] != plugin.id else {
            return
        }
        // Nothing would come back. It is looked at again once there is a way to the network.
        guard isOnline() || !plugin.needsNetwork else {
            return
        }
        // It would fail as before, and be told again.
        guard states[id] != .failed(.model(.ollamaNotRunning), plugin: plugin.id) else {
            lookForOllama()
            return
        }
        ask(id, plugin, byRule: true, languageName: languageName(recording.language))
    }

    /// Transcribed again while its summary was being made: the same plugin is asked once more, for the new
    /// transcript, by the rule or by hand as before.
    private func startOver(_ recording: Recording) {
        let plugin = library.plugins.first { $0.id == asked[recording.id] }
        drop(recording.id)
        // Silent after all, there is nothing to send.
        guard let plugin, let result = recording.result, Transcript.hasSpeech(result) else {
            stopWaiting(recording.id)
            return
        }
        ask(recording.id, plugin, byRule: recording.summaryWaiting == true, languageName: languageName(recording.language))
    }

    /// After a rule changed, or at launch: every recording that waits is looked at again. What is held stays so.
    public func checkWaiting() {
        saveAnswers()
        for recording in library.recordings where recording.summaryWaiting == true {
            look(at: recording.id)
        }
    }

    /// The user doesn't want this one summarized by itself after all.
    public func stopWaiting(_ id: Recording.ID) {
        forgetTries(of: id)
        if library.recording(id)?.summaryWaiting == true {
            try? library.update(id) { $0.summaryWaiting = nil }
        }
    }

    /// A plugin was changed, tested or deleted; `old` is how it was. One that can't be asked any more stops
    /// what was asked of it, and ends the wait of what its rule names it for once it is off or gone. One that only
    /// has to pass its test again is asked again after that for what a rule wanted. One that can be asked from now
    /// on, or passed another test, is asked for what waits for it. A new name or text changes nothing.
    public func pluginChanged(from old: Plugin) {
        let plugin = library.plugins.first { $0.id == old.id }
        // Where or how it is asked was changed, or it passed a test: what it was asked in vain may work now.
        let isTestedAnew = plugin?.testedAt != old.testedAt
        if isTestedAnew {
            changes += 1
            held = held.filter { $0.value != old.id }
        }
        guard plugin == nil || plugin?.isReady != old.isReady else {
            if isTestedAnew {
                checkWaiting()
            }
            return
        }
        if plugin?.isReady != true {
            for (id, pluginID) in asked where pluginID == old.id {
                if plugin?.isOn == true, library.recording(id)?.summaryWaiting == true {
                    drop(id)
                } else {
                    cancel(id)
                }
            }
        }
        if plugin?.isOn != true {
            for recording in library.recordings where recording.summaryWaiting == true {
                if (meeting(of: recording)?.summaryRule?.pluginID ?? defaultRule().pluginID) == old.id {
                    stopWaiting(recording.id)
                }
            }
        }
        checkWaiting()
    }

    /// Plugins were switched off: nothing is being made or waits for a summary any more, and switching them
    /// on again doesn't bring that back.
    public func stopAllWaiting() {
        for id in asked.keys {
            cancel(id)
        }
        for recording in library.recordings where recording.summaryWaiting == true {
            stopWaiting(recording.id)
        }
    }

    // MARK: What passes by itself

    /// Something happened that can have changed why a plugin was asked in vain: the Mac got a way to the network, or
    /// another one, woke up, or its user is back. Each recording that waits is asked for at most once for it.
    public func lookAgain() {
        changes += 1
        held = [:]
        checkWaiting()
    }

    /// How things were when a plugin was asked.
    struct AskStart {
        var byRule: Bool
        /// `changes` and `networkLosses` then.
        var changes: Int
        var losses: Int
    }

    /// What becomes of a summary that a rule asked for in vain.
    enum Outlook {
        /// It is asked for again as soon as the Mac has a way to the network, which can be now.
        case looksAgain
        /// It stays wanted, and is asked for again after the next `lookAgain`.
        case isHeld
        /// It isn't wanted any more.
        case isOver
    }

    /// A failure that passes by itself doesn't end what a rule wants. Nothing tells when it has passed, so the summary is
    /// held until something happens that can have changed it. Two are asked for again at once: one for which that
    /// happened while the plugin was asked, and, only once, one whose connection broke though the Mac never lost its
    /// way to the network, since nothing may happen after that.
    func outlook(after failure: PluginFailure, of plugin: Plugin, for recording: Recording, since start: AskStart) -> Outlook {
        guard start.byRule, recording.summaryWaiting == true else {
            return .isOver
        }
        let wasLost = !isOnline() || networkLosses() != start.losses
        let isNetwork = plugin.needsNetwork && (failure.isOffline || wasLost && failure.mayBeOffline)
        guard isNetwork || failure.isThisMacs else {
            return .isOver
        }
        if isNetwork, !isOnline() {
            return .looksAgain
        }
        if changes != start.changes {
            return .looksAgain
        }
        if isNetwork, failure.isOffline, askedOnceMore.insert(recording.id).inserted {
            return .looksAgain
        }
        return .isHeld
    }

    /// Its summary is there, or isn't wanted any more.
    func forgetTries(of id: Recording.ID) {
        ollamaTries[id] = nil
        askedOnceMore.remove(id)
        held[id] = nil
        toldHeld.remove(id)
    }

    // MARK: Ollama

    /// After this many tries in vain a recording waits no longer: an Ollama that goes away at every summary would
    /// be asked forever.
    static let mostOllamaTries = 3

    /// The rule asked Ollama while it wasn't running, as when it opens at login together with Tact: the recording
    /// goes on waiting, and is asked for once it runs. Returns how often that was in vain so far, or 0 when it
    /// isn't waited for: asked by hand, or given up.
    func waitForOllama(_ recording: Recording) -> Int {
        let tries = ollamaTries[recording.id, default: 0] + 1
        guard recording.summaryWaiting == true, tries < Self.mostOllamaTries else {
            return 0
        }
        ollamaTries[recording.id] = tries
        lookForOllama()
        return tries
    }

    /// Looks now and then whether Ollama runs, for as long as a recording waits for that.
    private func lookForOllama() {
        guard ollamaLook == nil else {
            return
        }
        ollamaLook = Task { [weak self, ollamaPause] in
            while true {
                try? await Task.sleep(for: ollamaPause)
                guard let self, !waitingForOllama.isEmpty else {
                    break
                }
                if await ollamaRuns() {
                    for id in waitingForOllama {
                        dismiss(id)
                        check(id)
                    }
                    break
                }
            }
            self?.ollamaLook = nil
        }
    }

    /// Their rule asked Ollama, which wasn't running, and still wants a summary.
    private var waitingForOllama: [Recording.ID] {
        library.recordings.filter { recording in
            guard recording.summaryWaiting == true, case .failed(.model(.ollamaNotRunning), _) = states[recording.id] else {
                return false
            }
            return true
        }.map(\.id)
    }
}

private extension Plugin {
    /// False when it writes on this Mac, or asks a server that runs here.
    var needsNetwork: Bool {
        destination.map { !PluginClient.isThisMac($0) } ?? false
    }
}

private extension PluginFailure {
    /// It can come of a missing network too, without saying so: Codex and Claude Code have words of their own for
    /// that, and an answer can just stop coming. While the Mac has no way to the network, that is why.
    var mayBeOffline: Bool {
        switch self {
        case .network, .timedOut, .interrupted, .model(.timedOut), .cli(_, .failed), .cli(_, .timedOut): true
        default: false
        }
    }

    /// The plugin was never asked, because of something on this Mac that passes: its Keychain is locked, or its login
    /// shell didn't say where the tool is.
    var isThisMacs: Bool {
        switch self {
        case .keysUnreadable, .cli(_, .shellSilent): true
        default: false
        }
    }
}
