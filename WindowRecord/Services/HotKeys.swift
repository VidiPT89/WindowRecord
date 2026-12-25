import AppKit
import Carbon.HIToolbox
import RecordCore

struct HotKey: Codable, Hashable {
    var keyCode: UInt32
    /// Carbon modifier flags.
    var modifiers: UInt32

    @MainActor var display: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + Self.name(of: keyCode)
    }

    init(keyCode: Int, modifiers: Int) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = UInt32(modifiers)
    }

    /// `nil` unless Command or Control is part of it: anything less would get in the way of typing.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard flags.contains(.command) || flags.contains(.control) else { return nil }
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        self.init(keyCode: Int(event.keyCode), modifiers: modifiers)
    }

    /// The character the key has on the current keyboard.
    @MainActor private static func name(of code: UInt32) -> String {
        if let special = KeyFilter.display(keyCode: Int(code), character: nil, modifiers: []) { return special }
        if code == UInt32(kVK_Space) { return "␣" }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var state: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes { bytes in
            _ = UCKeyTranslate(bytes.baseAddress!.assumingMemoryBound(to: UCKeyboardLayout.self), UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                               UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, 4, &length, &characters)
        }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}

enum HotKeyAction: String, CaseIterable, Identifiable {
    case record, pause, marker, draw, mute
    var id: String { rawValue }

    var standard: HotKey {
        switch self {
        case .record: HotKey(keyCode: kVK_ANSI_R, modifiers: cmdKey | optionKey)
        case .pause: HotKey(keyCode: kVK_ANSI_P, modifiers: cmdKey | optionKey)
        case .marker: HotKey(keyCode: kVK_ANSI_M, modifiers: cmdKey | optionKey)
        case .draw: HotKey(keyCode: kVK_ANSI_D, modifiers: cmdKey | optionKey)
        case .mute: HotKey(keyCode: kVK_ANSI_U, modifiers: cmdKey | optionKey)
        }
    }

    @MainActor var title: String {
        switch self {
        case .record: L("Start or finish")
        case .pause: L("Pause or resume")
        case .marker: L("Add a marker")
        case .draw: L("Draw on screen")
        case .mute: L("Mute or unmute the microphone")
        }
    }

    @MainActor var current: HotKey { AppSettings.shared.values.hotKeys[rawValue] ?? standard }
}

/// Global shortcuts through Carbon, which work anywhere and need no permission.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    var perform: (HotKeyAction) -> Void = { _ in }
    /// Shortcuts another app already owns.
    private(set) var refused: Set<HotKeyAction> = []
    private var references: [HotKeyAction: EventHotKeyRef] = [:]
    private var isInstalled = false
    /// Only the shortcut that starts a recording is taken from the other apps all the time.
    var isRecording = false { didSet { if isRecording != oldValue { reload() } } }

    func reload() {
        guard !AppEnvironment.isTesting else { return }
        install()
        suspend()
        refused = []
        for (index, action) in HotKeyAction.allCases.enumerated() {
            let key = action.current
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x5752_4543, id: UInt32(index))
            if RegisterEventHotKey(key.keyCode, key.modifiers, id, GetApplicationEventTarget(), 0, &reference) == noErr, let reference {
                references[action] = reference
            } else {
                refused.insert(action)
            }
        }
        guard !isRecording else { return }
        for action in HotKeyAction.allCases where action != .record { references.removeValue(forKey: action).map { _ = UnregisterEventHotKey($0) } }
    }

    /// While a new shortcut is being typed the current ones must not fire.
    func suspend() {
        references.values.forEach { UnregisterEventHotKey($0) }
        references = [:]
    }

    private func install() {
        guard !isInstalled else { return }
        isInstalled = true
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let index = Int(id.id)
            MainActor.assumeIsolated {
                guard HotKeyAction.allCases.indices.contains(index) else { return }
                HotKeyCenter.shared.perform(HotKeyAction.allCases[index])
            }
            return noErr
        }, 1, &type, nil, nil)
    }
}
