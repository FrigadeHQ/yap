import AppKit
import Carbon.HIToolbox

/// Carbon hotkeys always require a real key alongside modifiers, so a bare
/// modifier can't be one — we watch `flagsChanged` for a clean tap instead.
enum ModifierTrigger: String, CaseIterable, Identifiable {
    case none
    case rightShift, leftShift
    case rightCommand, leftCommand
    case rightOption, leftOption
    case rightControl, leftControl
    case function

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Off"
        case .rightShift: return "Right ⇧ Shift"
        case .leftShift: return "Left ⇧ Shift"
        case .rightCommand: return "Right ⌘ Command"
        case .leftCommand: return "Left ⌘ Command"
        case .rightOption: return "Right ⌥ Option"
        case .leftOption: return "Left ⌥ Option"
        case .rightControl: return "Right ⌃ Control"
        case .leftControl: return "Left ⌃ Control"
        case .function: return "fn"
        }
    }

    /// `flagsChanged` reports which key changed — the only way to tell left from right.
    var keyCode: UInt16? {
        switch self {
        case .none: return nil
        case .leftShift: return UInt16(kVK_Shift)
        case .rightShift: return UInt16(kVK_RightShift)
        case .leftCommand: return UInt16(kVK_Command)
        case .rightCommand: return UInt16(kVK_RightCommand)
        case .leftOption: return UInt16(kVK_Option)
        case .rightOption: return UInt16(kVK_RightOption)
        case .leftControl: return UInt16(kVK_Control)
        case .rightControl: return UInt16(kVK_RightControl)
        case .function: return UInt16(kVK_Function)
        }
    }

    var flag: NSEvent.ModifierFlags? {
        switch self {
        case .none: return nil
        case .leftShift, .rightShift: return .shift
        case .leftCommand, .rightCommand: return .command
        case .leftOption, .rightOption: return .option
        case .leftControl, .rightControl: return .control
        case .function: return .function
        }
    }
}

/// "Clean tap" means pressed and released quickly on its own — so holding
/// Right Shift to type a capital letter never fires the trigger.
@MainActor
final class ModifierHotkeyMonitor {
    var trigger: ModifierTrigger = .none {
        didSet { reset() }
    }
    var onTap: (() -> Void)?

    /// Reports the press right away, then what it turned out to be: a tap, a
    /// hold, or an abort when it was only a modifier for another key. Off, only
    /// taps are reported.
    var pushToTalkEnabled = false
    var onPress: (() -> Void)?
    var onHoldEnd: (() -> Void)?
    var onAbort: (() -> Void)?

    /// Longer than this and it was a hold, not a tap.
    private let maximumTapDuration: TimeInterval = 0.6

    private var monitors: [Any] = []
    private var isHolding = false
    private var usedInCombination = false
    private var pressedAt: Date?

    /// With push-to-talk on, a press at least this long is a hold.
    private let holdThreshold: TimeInterval = 0.5
    /// Set while a reported press is undecided or held. Event time, not the
    /// clock: starting the microphone can keep the main thread from seeing the
    /// release until later.
    private var pressBeganAt: TimeInterval?

    func start() {
        stop()

        // Global monitors observe other apps; local ones cover Yap's own windows.
        addGlobal(matching: .flagsChanged) { [weak self] event in self?.handleFlags(event) }
        addGlobal(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.handleOtherInput(event)
        }
        addLocal(matching: .flagsChanged) { [weak self] event in self?.handleFlags(event) }
        addLocal(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.handleOtherInput(event)
        }
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        reset()
    }

    private func addGlobal(matching mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> Void) {
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in
            Task { @MainActor in handler(event) }
        }) {
            monitors.append(monitor)
        }
    }

    private func addLocal(matching mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> Void) {
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            Task { @MainActor in handler(event) }
            return event
        }) {
            monitors.append(monitor)
        }
    }

    private func reset() {
        isHolding = false
        usedInCombination = false
        pressedAt = nil
        if pressBeganAt != nil {
            pressBeganAt = nil
            onHoldEnd?()
        }
    }

    func handleOtherInput(_ event: NSEvent) {
        usedInCombination = true
        if let began = pressBeganAt, event.timestamp - began < holdThreshold {
            pressBeganAt = nil
            onAbort?()
        }
    }

    func handleFlags(_ event: NSEvent) {
        guard let keyCode = trigger.keyCode, let flag = trigger.flag else { return }

        guard event.keyCode == keyCode else {
            // A different modifier moved while ours was held — that's a combo.
            if isHolding { handleOtherInput(event) }
            return
        }

        // Letting go always settles a reported press, whatever else was pressed
        // meanwhile: Escape to cancel, say.
        if let began = pressBeganAt {
            pressBeganAt = nil
            reset()
            if event.timestamp - began < holdThreshold { onTap?() } else { onHoldEnd?() }
            return
        }

        let isDown = event.modifierFlags.contains(flag)
        if isDown {
            // The flag covers both sides, so with the other Shift still down
            // this is our key coming up, not a new press.
            if pushToTalkEnabled, isHolding {
                reset()
                return
            }

            isHolding = true
            usedInCombination = false
            pressedAt = Date()
            // The low bits have one per physical key, so they also catch the
            // same modifier held on the other side.
            let isAlone = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == flag
                && (event.modifierFlags.rawValue & 0x207F).nonzeroBitCount <= 1
            if pushToTalkEnabled, isAlone, NSEvent.pressedMouseButtons == 0 {
                pressBeganAt = event.timestamp
                onPress?()
            }
            return
        }

        guard isHolding else { return }
        isHolding = false
        let heldFor = pressedAt.map { Date().timeIntervalSince($0) } ?? .greatestFiniteMagnitude
        pressedAt = nil

        let noModifiersRemain = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .isEmpty

        if !usedInCombination, heldFor < maximumTapDuration, noModifiersRemain {
            onTap?()
        }
    }
}
