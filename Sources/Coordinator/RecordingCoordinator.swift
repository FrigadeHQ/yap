import Foundation
import Observation

// System dependencies are injected as protocols so this logic can be unit-tested with fakes.
@MainActor
@Observable
final class RecordingCoordinator {
    enum State: Equatable {
        case idle, recording, transcribing, inserting
    }

    private(set) var state: State = .idle
    private(set) var lastOutcome: InjectionOutcome?

    private let session: DictationSessioning
    private let injector: TextInjecting
    private let history: HistoryStoring
    private let hud: HUDControlling
    private let sounds: SoundPlaying
    private let cleaner: TranscriptCleaning
    private let cleanupEnabled: () -> Bool
    private let vocabulary: () -> [String]
    private let deviceName: () -> String?

    private var startedAt: Date?

    /// Tracks a recording that a held key owns, so letting go never stops one
    /// that was started some other way, or that has already ended.
    private enum Hold {
        case none, starting, failed, active, releasedWhileStarting, aborted
    }

    private var hold: Hold = .none
    private var toggleAfterAbort = false

    private var cancelArmed = false
    private var cancelArmTask: Task<Void, Never>?
    private let cancelArmWindow: Duration = .milliseconds(2500)

    init(
        session: DictationSessioning,
        injector: TextInjecting,
        history: HistoryStoring,
        hud: HUDControlling,
        sounds: SoundPlaying,
        cleaner: TranscriptCleaning,
        cleanupEnabled: @escaping () -> Bool,
        vocabulary: @escaping () -> [String],
        deviceName: @escaping () -> String?
    ) {
        self.session = session
        self.injector = injector
        self.history = history
        self.hud = hud
        self.sounds = sounds
        self.cleaner = cleaner
        self.cleanupEnabled = cleanupEnabled
        self.vocabulary = vocabulary
        self.deviceName = deviceName

        session.onLevel = { [weak self] level in self?.hud.setLevel(level) }
        session.onPartial = { [weak self] text in self?.hud.setPartial(text) }

        hud.setActions(
            onConfirm: { [weak self] in Task { await self?.toggle() } },
            onCancel: { [weak self] in Task { await self?.cancel() } }
        )
    }

    func cancel() async {
        guard state == .recording else { return }
        disarmCancel()
        if hold != .aborted { hold = .none }
        state = .transcribing
        sounds.playStop()
        hud.hide(after: 0)
        _ = try? await session.stop()
        state = .idle
    }

    // Two-step cancel: first press arms it, a second press within the window discards. Prevents a stray Escape (dismissing a menu, say) from destroying a dictation in progress.
    func handleEscape() {
        guard state == .recording else { return }

        if cancelArmed {
            disarmCancel()
            Task { await cancel() }
            return
        }

        cancelArmed = true
        hud.setPhase(.confirmCancel)
        cancelArmTask = Task { [weak self] in
            try? await Task.sleep(for: self?.cancelArmWindow ?? .milliseconds(2500))
            guard !Task.isCancelled, let self, self.cancelArmed else { return }
            self.cancelArmed = false
            if self.state == .recording { self.hud.setPhase(.listening) }
        }
    }

    private func disarmCancel() {
        cancelArmTask?.cancel()
        cancelArmTask = nil
        cancelArmed = false
    }

    func toggle() async {
        // The shortcut can include the trigger key, whose press is still being
        // discarded when the rest of it arrives. Let that finish first.
        if hold == .aborted {
            toggleAfterAbort = true
            return
        }

        switch state {
        case .idle:
            await startRecording()
        case .recording:
            await stopRecording()
        case .transcribing, .inserting:
            break
        }
    }

    func beginHold() async {
        guard state == .idle else { return }
        hold = .starting
        await startRecording()

        switch hold {
        case .starting:
            hold = state == .recording ? .active : .failed
        case .releasedWhileStarting:
            hold = .none
            if state == .recording { await stopRecording() }
        case .aborted:
            await finishAbort()
        case .none, .failed, .active:
            break
        }
    }

    /// A press that turned out to be a tap: hands-free from here on if it just
    /// started a recording, otherwise a plain toggle.
    func tap() async {
        switch hold {
        case .starting, .active:
            hold = .none
        case .failed:
            // The press already tried and failed; don't try again on release.
            hold = .none
        case .none:
            await toggle()
        case .releasedWhileStarting, .aborted:
            break
        }
    }

    /// The key was only a modifier for another key, so drop what it started.
    func abortHold() async {
        switch hold {
        case .starting:
            hold = .aborted
        case .active:
            hold = .aborted
            await finishAbort()
        case .failed:
            hold = .none
        case .none, .releasedWhileStarting, .aborted:
            break
        }
    }

    private func finishAbort() async {
        await cancel()
        hold = .none
        if toggleAfterAbort {
            toggleAfterAbort = false
            await toggle()
        }
    }

    func endHold() async {
        switch hold {
        case .starting:
            // Stopping a session that is still starting loses what was said, so
            // leave it to beginHold to stop once the start has finished.
            hold = .releasedWhileStarting
        case .active:
            await stopRecording()
        case .failed:
            hold = .none
        case .none, .releasedWhileStarting, .aborted:
            break
        }
    }

    private func startRecording() async {
        // Capture the target app BEFORE any Yap UI appears, so the paste goes to where the user actually was.
        injector.captureTarget()

        state = .recording
        startedAt = Date()
        sounds.playStart()
        hud.show(device: deviceName())
        hud.setPhase(.listening)

        do {
            try await session.start()
        } catch {
            NSLog("Yap: failed to start recording: \(error.localizedDescription)")
            hud.hide(after: 0)
            state = .idle
        }
    }

    private func stopRecording() async {
        disarmCancel()
        hold = .none
        state = .transcribing
        sounds.playStop()
        hud.setPhase(.transcribing)

        do {
            let raw = try await session.stop()
            var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !text.isEmpty else {
                hud.hide(after: 0)
                state = .idle
                return
            }

            // Deterministic passes first: instant, on device, no model needed.
            text = FillerRemoval.strip(text)
            let terms = vocabulary()
            if !terms.isEmpty {
                text = DictionaryCorrection.correctFirstLetterMisses(in: text, terms: terms)
            }

            // Removing fillers can empty a transcript that was only "um uh".
            guard !text.isEmpty else {
                hud.hide(after: 0)
                state = .idle
                return
            }

            // Cleanup also applies the dictionary to messier mis-hearings. If you
            // want your transcript cleaned, you want your names right too, so the
            // two ride the same setting and run in one pass.
            if cleanupEnabled(), cleaner.isAvailable {
                hud.setPhase(.cleaning)
                text = await cleaner.process(text, cleanup: true, vocabulary: terms)
            }

            state = .inserting
            let outcome = await injector.deliver(text)
            lastOutcome = outcome
            if case .blockedBySecureInput(let holder) = outcome {
                NSLog("Yap: paste blocked by secure input held by \(holder ?? "another app"); text left on clipboard")
            }

            let duration = startedAt.map { Date().timeIntervalSince($0) }
            history.save(text: text, duration: duration, device: deviceName())

            hud.hide(after: 0)
        } catch {
            NSLog("Yap: failed to finish recording: \(error.localizedDescription)")
            hud.hide(after: 0)
        }
        state = .idle
    }
}
