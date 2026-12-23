import AppKit
import Carbon.HIToolbox
import Testing
@testable import Yap

@MainActor
struct ModifierHotkeyMonitorTests {
    private final class Log {
        var events: [String] = []
    }

    private func makeMonitor(pushToTalk: Bool) -> (ModifierHotkeyMonitor, Log) {
        let monitor = ModifierHotkeyMonitor()
        let log = Log()
        monitor.trigger = .rightShift
        monitor.pushToTalkEnabled = pushToTalk
        monitor.onTap = { log.events.append("tap") }
        monitor.onPress = { log.events.append("press") }
        monitor.onHoldEnd = { log.events.append("end") }
        monitor.onAbort = { log.events.append("abort") }
        return (monitor, log)
    }

    private func event(
        _ key: Int, _ flags: NSEvent.ModifierFlags, at time: TimeInterval,
        type: NSEvent.EventType = .flagsChanged
    ) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags, timestamp: time,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: UInt16(key)
        ))
    }

    @Test func onlyTapsAreReportedWhenPushToTalkIsOff() async throws {
        let (monitor, log) = makeMonitor(pushToTalk: false)

        monitor.handleFlags(try event(kVK_RightShift, .shift, at: 0))
        monitor.handleFlags(try event(kVK_RightShift, [], at: 0.1))
        #expect(log.events == ["tap"])

        monitor.handleFlags(try event(kVK_RightShift, .shift, at: 1))
        // This path still measures with the clock.
        try await Task.sleep(for: .milliseconds(700))
        monitor.handleFlags(try event(kVK_RightShift, [], at: 1.7))
        #expect(log.events == ["tap"])
    }

    @Test func quickPressIsATap() throws {
        let (monitor, log) = makeMonitor(pushToTalk: true)

        monitor.handleFlags(try event(kVK_RightShift, .shift, at: 0))
        #expect(log.events == ["press"])

        monitor.handleFlags(try event(kVK_RightShift, [], at: 0.49))
        #expect(log.events == ["press", "tap"])
    }

    @Test func longPressIsAHold() throws {
        let (monitor, log) = makeMonitor(pushToTalk: true)

        monitor.handleFlags(try event(kVK_RightShift, .shift, at: 0))
        monitor.handleFlags(try event(kVK_RightShift, [], at: 0.5))

        #expect(log.events == ["press", "end"])
    }

    @Test func typingBeforeTheThresholdAborts() throws {
        let (monitor, log) = makeMonitor(pushToTalk: true)

        monitor.handleFlags(try event(kVK_RightShift, .shift, at: 0))
        monitor.handleOtherInput(try event(kVK_ANSI_A, .shift, at: 0.1, type: .keyDown))
        monitor.handleOtherInput(try event(kVK_ANSI_B, .shift, at: 0.2, type: .keyDown))
        monitor.handleFlags(try event(kVK_RightShift, [], at: 0.3))

        #expect(log.events == ["press", "abort"])
    }

    @Test func otherInputDuringAHoldDoesNotEndIt() throws {
        let (monitor, log) = makeMonitor(pushToTalk: true)

        monitor.handleFlags(try event(kVK_RightShift, .shift, at: 0))
        monitor.handleOtherInput(try event(kVK_Escape, .shift, at: 1, type: .keyDown))
        #expect(log.events == ["press"])

        monitor.handleFlags(try event(kVK_RightShift, [], at: 2))
        #expect(log.events == ["press", "end"])
    }

    @Test func releaseEndsAHoldEvenWithTheOtherShiftDown() throws {
        let (monitor, log) = makeMonitor(pushToTalk: true)

        monitor.handleFlags(try event(kVK_RightShift, .shift, at: 0))
        monitor.handleFlags(try event(kVK_Shift, .shift, at: 1))
        monitor.handleFlags(try event(kVK_RightShift, .shift, at: 2))

        #expect(log.events == ["press", "end"])
    }

    @Test func pressWithTheOtherShiftAlreadyDownIsIgnored() throws {
        let (monitor, log) = makeMonitor(pushToTalk: true)
        // Device bits as the hardware reports them: left 0x2, right 0x4.
        let left = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.shift.rawValue | 0x2)
        let both = NSEvent.ModifierFlags(rawValue: left.rawValue | 0x4)

        monitor.handleFlags(try event(kVK_Shift, left, at: 0))
        monitor.handleFlags(try event(kVK_RightShift, both, at: 0.1))
        monitor.handleFlags(try event(kVK_RightShift, left, at: 0.2))
        monitor.handleFlags(try event(kVK_Shift, [], at: 0.3))

        #expect(log.events.isEmpty)
    }

    @Test func releaseWithTheOtherShiftDownIsNotANewPress() throws {
        let (monitor, log) = makeMonitor(pushToTalk: true)

        monitor.handleFlags(try event(kVK_RightShift, .shift, at: 0))
        monitor.handleFlags(try event(kVK_Shift, .shift, at: 0.1))
        monitor.handleFlags(try event(kVK_RightShift, .shift, at: 0.2))
        monitor.handleFlags(try event(kVK_Shift, [], at: 0.3))

        #expect(log.events == ["press", "abort"])
    }
}
