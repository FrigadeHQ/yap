import Testing
@testable import Yap

@MainActor
final class FakeSession: DictationSessioning {
    var onLevel: ((Float) -> Void)?
    var onPartial: ((String) -> Void)?
    var textToReturn = "hello world"
    var startCalled = 0
    var stopCalled = 0
    /// Lets a test keep `start()` in flight.
    var whileStarting: (() async -> Void)?
    var startError: Error?

    func start() async throws {
        startCalled += 1
        await whileStarting?()
        if let startError { throw startError }
    }
    func stop() async throws -> String { stopCalled += 1; return textToReturn }
}

@MainActor
final class FakeInjector: TextInjecting {
    var outcome: InjectionOutcome = .pasted
    var delivered: [String] = []
    var targetCaptures = 0

    func captureTarget() { targetCaptures += 1 }
    func deliver(_ text: String) async -> InjectionOutcome {
        delivered.append(text)
        return outcome
    }
}

@MainActor
final class FakeHistory: HistoryStoring {
    var saved: [String] = []
    func save(text: String, duration: Double?, device: String?) { saved.append(text) }
}

@MainActor
final class FakeHUD: HUDControlling {
    var phases: [HUDPhase] = []
    var shown = 0
    var hidden = 0
    var onConfirm: (() -> Void)?
    var onCancel: (() -> Void)?

    func show(device: String?) { shown += 1 }
    func setPhase(_ phase: HUDPhase) { phases.append(phase) }
    func setLevel(_ level: Float) {}
    func setPartial(_ text: String) {}
    func hide(after seconds: Double) { hidden += 1 }
    func setActions(onConfirm: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }
}

final class FakeSounds: SoundPlaying {
    func playStart() {}
    func playStop() {}
}

@MainActor
final class FakeCleaner: TranscriptCleaning {
    var isAvailable = true
    var transform: (String) -> String = { $0 }
    var cleaned: [String] = []

    func process(_ text: String, cleanup: Bool, vocabulary: [String]) async -> String {
        cleaned.append(text)
        return transform(text)
    }
}

@MainActor
private func makeCoordinator(
    session: FakeSession? = nil,
    injector: FakeInjector? = nil,
    history: FakeHistory? = nil,
    hud: FakeHUD? = nil,
    cleaner: FakeCleaner? = nil,
    cleanupEnabled: Bool = false,
    vocabulary: [String] = []
) -> RecordingCoordinator {
    RecordingCoordinator(
        session: session ?? FakeSession(),
        injector: injector ?? FakeInjector(),
        history: history ?? FakeHistory(),
        hud: hud ?? FakeHUD(),
        sounds: FakeSounds(),
        cleaner: cleaner ?? FakeCleaner(),
        cleanupEnabled: { cleanupEnabled },
        vocabulary: { vocabulary },
        deviceName: { "Test Mic" }
    )
}

@MainActor
struct RecordingCoordinatorTests {
    @Test func startsIdle() {
        let coordinator = makeCoordinator()
        #expect(coordinator.state == .idle)
    }

    @Test func toggleStartsRecording() async {
        let session = FakeSession()
        let coordinator = makeCoordinator(session: session)
        await coordinator.toggle()
        #expect(coordinator.state == .recording)
        #expect(session.startCalled == 1)
    }

    @Test func capturesTargetAppBeforeShowingAnyUI() async {
        let injector = FakeInjector()
        let hud = FakeHUD()
        let coordinator = makeCoordinator(injector: injector, hud: hud)

        await coordinator.toggle()

        // Must happen on start, not at insert time, or the HUD could be mistaken
        // for the target.
        #expect(injector.targetCaptures == 1)
        #expect(hud.shown == 1)
    }

    @Test func fullCycleInsertsAndSaves() async {
        let session = FakeSession()
        let injector = FakeInjector()
        let history = FakeHistory()
        let coordinator = makeCoordinator(session: session, injector: injector, history: history)

        await coordinator.toggle()
        await coordinator.toggle()

        #expect(coordinator.state == .idle)
        #expect(session.stopCalled == 1)
        #expect(injector.delivered == ["hello world"])
        #expect(history.saved == ["hello world"])
        #expect(coordinator.lastOutcome == .pasted)
    }

    @Test func emptyTranscriptIsNotSavedOrInserted() async {
        let session = FakeSession()
        session.textToReturn = "   \n  "
        let injector = FakeInjector()
        let history = FakeHistory()
        let coordinator = makeCoordinator(session: session, injector: injector, history: history)

        await coordinator.toggle()
        await coordinator.toggle()

        #expect(history.saved.isEmpty)
        #expect(injector.delivered.isEmpty)
        #expect(coordinator.state == .idle)
    }

    @Test func nonEditableTargetLeavesTextOnClipboard() async {
        let session = FakeSession()
        let injector = FakeInjector()
        injector.outcome = .leftOnClipboard
        let history = FakeHistory()
        let coordinator = makeCoordinator(session: session, injector: injector, history: history)

        await coordinator.toggle()
        await coordinator.toggle()

        // Still saved to history even when it couldn't be pasted.
        #expect(history.saved == ["hello world"])
        #expect(coordinator.lastOutcome == .leftOnClipboard)
    }

    @Test func cancelDiscardsWithoutInsertingOrSaving() async {
        let session = FakeSession()
        let injector = FakeInjector()
        let history = FakeHistory()
        let coordinator = makeCoordinator(session: session, injector: injector, history: history)

        await coordinator.toggle()
        await coordinator.cancel()

        #expect(coordinator.state == .idle)
        #expect(session.stopCalled == 1) // capture is still torn down
        #expect(injector.delivered.isEmpty)
        #expect(history.saved.isEmpty)
    }

    @Test func firstEscapeArmsCancelButKeepsRecording() async {
        let session = FakeSession()
        let hud = FakeHUD()
        let coordinator = makeCoordinator(session: session, hud: hud)

        await coordinator.toggle()
        coordinator.handleEscape()

        #expect(coordinator.state == .recording)
        #expect(hud.phases.contains(.confirmCancel))
        #expect(session.stopCalled == 0)
    }

    @Test func secondEscapeDiscardsTheDictation() async {
        let session = FakeSession()
        let injector = FakeInjector()
        let history = FakeHistory()
        let coordinator = makeCoordinator(session: session, injector: injector, history: history)

        await coordinator.toggle()
        coordinator.handleEscape()
        coordinator.handleEscape()

        // handleEscape spawns the cancel, so let it settle.
        try? await Task.sleep(nanoseconds: 100_000_000)

        #expect(coordinator.state == .idle)
        #expect(injector.delivered.isEmpty)
        #expect(history.saved.isEmpty)
    }

    @Test func escapeIsIgnoredWhenNotRecording() async {
        let hud = FakeHUD()
        let coordinator = makeCoordinator(hud: hud)

        coordinator.handleEscape()

        #expect(coordinator.state == .idle)
        #expect(!hud.phases.contains(.confirmCancel))
    }

    @Test func cancelIsIgnoredWhenNotRecording() async {
        let session = FakeSession()
        let coordinator = makeCoordinator(session: session)

        await coordinator.cancel()

        #expect(coordinator.state == .idle)
        #expect(session.stopCalled == 0)
    }

    @Test func cleanedTextIsInsertedAndSaved() async {
        let session = FakeSession()
        session.textToReturn = "um so hello world"
        let injector = FakeInjector()
        let history = FakeHistory()
        let hud = FakeHUD()
        let cleaner = FakeCleaner()
        cleaner.transform = { _ in "Hello world." }
        let coordinator = makeCoordinator(
            session: session, injector: injector, history: history, hud: hud,
            cleaner: cleaner, cleanupEnabled: true
        )

        await coordinator.toggle()
        await coordinator.toggle()

        // Fillers are stripped deterministically before the model sees the text.
        #expect(cleaner.cleaned == ["So hello world"])
        #expect(injector.delivered == ["Hello world."])
        #expect(history.saved == ["Hello world."])
        #expect(hud.phases.contains(.cleaning))
    }

    @Test func cleanupIsSkippedWhenDisabled() async {
        let injector = FakeInjector()
        let hud = FakeHUD()
        let cleaner = FakeCleaner()
        cleaner.transform = { _ in "should not appear" }
        let coordinator = makeCoordinator(
            injector: injector, hud: hud, cleaner: cleaner, cleanupEnabled: false
        )

        await coordinator.toggle()
        await coordinator.toggle()

        #expect(cleaner.cleaned.isEmpty)
        #expect(injector.delivered == ["hello world"])
        #expect(!hud.phases.contains(.cleaning))
    }

    @Test func cleanupIsSkippedWhenModelUnavailable() async {
        let injector = FakeInjector()
        let hud = FakeHUD()
        let cleaner = FakeCleaner()
        cleaner.isAvailable = false
        cleaner.transform = { _ in "should not appear" }
        let coordinator = makeCoordinator(
            injector: injector, hud: hud, cleaner: cleaner, cleanupEnabled: true
        )

        await coordinator.toggle()
        await coordinator.toggle()

        #expect(cleaner.cleaned.isEmpty)
        #expect(injector.delivered == ["hello world"])
        #expect(!hud.phases.contains(.cleaning))
    }

    @Test func trimsWhitespaceBeforeInserting() async {
        let session = FakeSession()
        session.textToReturn = "  padded text  "
        let injector = FakeInjector()
        let coordinator = makeCoordinator(session: session, injector: injector)

        await coordinator.toggle()
        await coordinator.toggle()

        #expect(injector.delivered == ["padded text"])
    }

    @Test func holdRecordsUntilReleasedThenInsertsOnce() async {
        let session = FakeSession()
        let injector = FakeInjector()
        let coordinator = makeCoordinator(session: session, injector: injector)

        await coordinator.beginHold()
        #expect(coordinator.state == .recording)
        #expect(injector.delivered.isEmpty)

        await coordinator.endHold()
        #expect(coordinator.state == .idle)
        #expect(session.stopCalled == 1)
        #expect(injector.delivered == ["hello world"])
    }

    @Test func releasingAfterCancelInsertsNothingAndStartsNothing() async {
        let session = FakeSession()
        let injector = FakeInjector()
        let history = FakeHistory()
        let coordinator = makeCoordinator(session: session, injector: injector, history: history)

        await coordinator.beginHold()
        coordinator.handleEscape()
        coordinator.handleEscape()
        // handleEscape spawns the cancel, so let it settle.
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(coordinator.state == .idle)

        await coordinator.endHold()

        #expect(coordinator.state == .idle)
        #expect(session.startCalled == 1)
        #expect(session.stopCalled == 1)
        #expect(injector.delivered.isEmpty)
        #expect(history.saved.isEmpty)
    }

    @Test func releasingAfterOneEscapeStillInserts() async {
        let injector = FakeInjector()
        let coordinator = makeCoordinator(injector: injector)

        await coordinator.beginHold()
        coordinator.handleEscape()
        await coordinator.endHold()

        #expect(coordinator.state == .idle)
        #expect(injector.delivered == ["hello world"])
    }

    @Test func releasingAfterConfirmingInTheHUDDoesNotInsertTwice() async {
        let session = FakeSession()
        let injector = FakeInjector()
        let hud = FakeHUD()
        let coordinator = makeCoordinator(session: session, injector: injector, hud: hud)

        await coordinator.beginHold()
        hud.onConfirm?()
        // onConfirm spawns the stop, so let it settle.
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(injector.delivered == ["hello world"])

        await coordinator.endHold()

        #expect(coordinator.state == .idle)
        #expect(session.startCalled == 1)
        #expect(injector.delivered == ["hello world"])
    }

    @Test func holdLeavesAToggledRecordingRunning() async {
        let session = FakeSession()
        let coordinator = makeCoordinator(session: session)

        await coordinator.toggle()
        await coordinator.beginHold()
        await coordinator.endHold()

        #expect(coordinator.state == .recording)
        #expect(session.startCalled == 1)
        #expect(session.stopCalled == 0)
    }

    @Test func releasingWhileStartingStopsOnceTheStartFinishes() async {
        let session = FakeSession()
        let injector = FakeInjector()
        let (gate, opener) = AsyncStream<Void>.makeStream()
        session.whileStarting = { for await _ in gate {} }
        let coordinator = makeCoordinator(session: session, injector: injector)

        let holding = Task { await coordinator.beginHold() }
        while session.startCalled == 0 { await Task.yield() }
        await coordinator.endHold()
        #expect(session.stopCalled == 0)

        opener.finish()
        await holding.value

        #expect(coordinator.state == .idle)
        #expect(session.stopCalled == 1)
        #expect(injector.delivered == ["hello world"])
    }

    @Test func tapKeepsTheRecordingItsPressStartedUntilTheNextTap() async {
        let session = FakeSession()
        let injector = FakeInjector()
        let coordinator = makeCoordinator(session: session, injector: injector)

        await coordinator.beginHold()
        await coordinator.tap()
        #expect(coordinator.state == .recording)
        #expect(session.stopCalled == 0)

        await coordinator.beginHold()
        await coordinator.tap()
        #expect(coordinator.state == .idle)
        #expect(session.startCalled == 1)
        #expect(injector.delivered == ["hello world"])
    }

    @Test func tapWithoutAPressToggles() async {
        let injector = FakeInjector()
        let coordinator = makeCoordinator(injector: injector)

        await coordinator.tap()
        #expect(coordinator.state == .recording)

        await coordinator.tap()
        #expect(injector.delivered == ["hello world"])
    }

    @Test func abortDiscardsOnlyWhatThePressStarted() async {
        let session = FakeSession()
        let injector = FakeInjector()
        let coordinator = makeCoordinator(session: session, injector: injector)

        await coordinator.beginHold()
        await coordinator.abortHold()
        #expect(coordinator.state == .idle)
        #expect(injector.delivered.isEmpty)

        await coordinator.toggle()
        await coordinator.beginHold()
        await coordinator.abortHold()
        #expect(coordinator.state == .recording)
    }

    @Test func toggleDuringAnAbortStartsAfresh() async {
        // The shortcut includes the trigger key: its press starts a recording,
        // the next key aborts it, and then the shortcut itself arrives.
        let session = FakeSession()
        let injector = FakeInjector()
        let (gate, opener) = AsyncStream<Void>.makeStream()
        session.whileStarting = { for await _ in gate {} }
        let coordinator = makeCoordinator(session: session, injector: injector)

        let holding = Task { await coordinator.beginHold() }
        while session.startCalled == 0 { await Task.yield() }
        await coordinator.abortHold()
        await coordinator.toggle()

        opener.finish()
        await holding.value

        #expect(coordinator.state == .recording)
        #expect(session.startCalled == 2)
        #expect(session.stopCalled == 1)
        #expect(injector.delivered.isEmpty)
    }

    @Test func tapDoesNotRetryAStartThatFailedOnPress() async {
        let session = FakeSession()
        session.startError = TranscriptionError.unsupportedLocale
        let coordinator = makeCoordinator(session: session)

        await coordinator.beginHold()
        await coordinator.tap()
        #expect(session.startCalled == 1)

        await coordinator.beginHold()
        await coordinator.tap()
        #expect(session.startCalled == 2)
        #expect(coordinator.state == .idle)
    }

    @Test func abortWhileStartingDiscardsOnceTheStartFinishes() async {
        let session = FakeSession()
        let injector = FakeInjector()
        let (gate, opener) = AsyncStream<Void>.makeStream()
        session.whileStarting = { for await _ in gate {} }
        let coordinator = makeCoordinator(session: session, injector: injector)

        let holding = Task { await coordinator.beginHold() }
        while session.startCalled == 0 { await Task.yield() }
        await coordinator.abortHold()
        #expect(session.stopCalled == 0)

        opener.finish()
        await holding.value

        #expect(coordinator.state == .idle)
        #expect(session.stopCalled == 1)
        #expect(injector.delivered.isEmpty)
    }
}
