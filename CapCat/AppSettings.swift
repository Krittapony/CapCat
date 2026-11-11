import SwiftUI
import Carbon.HIToolbox

/// Actions that can be triggered from a global keyboard shortcut.
enum HotKeyAction: String, CaseIterable, Identifiable, Codable {
    case captureArea
    case captureFullScreen
    case capturePreviousArea
    case captureText
    case recordArea
    case recordFullScreen
    case saveReplay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captureArea: "จับภาพเฉพาะส่วน"
        case .captureFullScreen: "จับภาพเต็มจอ"
        case .capturePreviousArea: "จับภาพพื้นที่เดิม"
        case .captureText: "คัดลอกข้อความจากจอ"
        case .recordArea: "อัดวิดีโอเฉพาะส่วน"
        case .recordFullScreen: "อัดวิดีโอเต็มจอ"
        case .saveReplay: "เก็บคลิปย้อนหลัง"
        }
    }

    var subtitle: String {
        switch self {
        case .captureArea: "ลากเลือกพื้นที่ แล้ววาดวงก่อนส่ง"
        case .captureFullScreen: "จับทั้งจอที่เมาส์อยู่"
        case .capturePreviousArea: "จับพื้นที่เดิมซ้ำทันที เหมาะกับเทสซ้ำ"
        case .captureText: "OCR ข้อความ error / log ไปคลิปบอร์ด (ไทย + อังกฤษ)"
        case .recordArea: "อัดเฉพาะส่วนพร้อมแสดงการคลิก"
        case .recordFullScreen: "อัดทั้งจอ กดซ้ำเพื่อหยุด"
        case .saveReplay: "บั๊กเพิ่งเกิด? เก็บวิดีโอวินาทีล่าสุดทันที"
        }
    }

    var symbol: String {
        switch self {
        case .captureArea: "viewfinder"
        case .captureFullScreen: "display"
        case .capturePreviousArea: "arrow.counterclockwise.circle"
        case .captureText: "text.viewfinder"
        case .recordArea: "record.circle"
        case .recordFullScreen: "video.fill"
        case .saveReplay: "gobackward"
        }
    }

    var tint: Color {
        switch self {
        case .captureArea: .blue
        case .captureFullScreen: .indigo
        case .capturePreviousArea: .teal
        case .captureText: .green
        case .recordArea: .red
        case .recordFullScreen: .pink
        case .saveReplay: .orange
        }
    }

    var isRecording: Bool { self == .recordArea || self == .recordFullScreen }

    /// Defaults use ⌥⇧ + number so they don't collide with the system ⌘⇧3/4/5 shortcuts.
    var defaultCombo: KeyCombo {
        let modifiers = UInt32(optionKey | shiftKey)
        let keyCode: Int
        switch self {
        case .captureArea: keyCode = kVK_ANSI_1
        case .captureFullScreen: keyCode = kVK_ANSI_2
        case .capturePreviousArea: keyCode = kVK_ANSI_3
        case .recordArea: keyCode = kVK_ANSI_4
        case .recordFullScreen: keyCode = kVK_ANSI_5
        case .captureText: keyCode = kVK_ANSI_6
        case .saveReplay: keyCode = kVK_ANSI_7
        }
        return KeyCombo(keyCode: UInt32(keyCode), carbonModifiers: modifiers)
    }
}

/// A key + modifier combination stored in Carbon format so it can be registered as a global hot key.
struct KeyCombo: Codable, Hashable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    init(event: NSEvent) {
        keyCode = UInt32(event.keyCode)
        var modifiers: UInt32 = 0
        let flags = event.modifierFlags
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        carbonModifiers = modifiers
    }

    /// Shift alone is not enough for a global shortcut; it would hijack normal typing.
    var isValidGlobalShortcut: Bool {
        carbonModifiers & UInt32(cmdKey | optionKey | controlKey) != 0 || Self.functionKeyCodes.contains(Int(keyCode))
    }

    var modifierSymbols: String {
        var result = ""
        if carbonModifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result
    }

    var keyName: String { Self.keyNames[Int(keyCode)] ?? "#\(keyCode)" }

    var displayString: String { modifierSymbols + keyName }

    /// SwiftUI equivalent, used only to display the shortcut next to menu items.
    var keyboardShortcut: KeyboardShortcut? {
        guard keyName.count == 1, let character = keyName.lowercased().first else { return nil }
        var modifiers: SwiftUI.EventModifiers = []
        if carbonModifiers & UInt32(controlKey) != 0 { modifiers.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { modifiers.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { modifiers.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { modifiers.insert(.command) }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: modifiers)
    }

    private static let functionKeyCodes: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19
    ]

    /// Layout-independent names keyed by virtual key code (ANSI layout).
    private static let keyNames: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
        kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
        kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
        kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
        kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19"
    ]
}

/// What happens immediately after a screenshot is taken.
enum AfterCaptureAction: String, CaseIterable, Identifiable {
    case openEditor
    case copy
    case save
    case copyAndSave

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openEditor: "เปิด Editor เพื่อวาด/วงก่อน"
        case .copy: "Copy ไปคลิปบอร์ดทันที"
        case .save: "Save ลงโฟลเดอร์ทันที"
        case .copyAndSave: "Copy และ Save ทันที"
        }
    }
}

enum ImageFormat: String, CaseIterable, Identifiable {
    case png
    case jpeg

    var id: String { rawValue }
    var title: String { self == .png ? "PNG (คมชัด)" : "JPEG (ไฟล์เล็ก)" }
    var fileExtension: String { self == .png ? "png" : "jpg" }
}

/// User preferences, persisted to UserDefaults on every change.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private enum Keys {
        static let afterCapture = "afterCapture"
        static let imageFormat = "imageFormat"
        static let saveFolderPath = "saveFolderPath"
        static let playSound = "playSound"
        static let closeEditorAfterExport = "closeEditorAfterExport"
        static let videoFPS = "videoFPS"
        static let showCursor = "showCursor"
        static let showMouseClicks = "showMouseClicks"
        static let captureSystemAudio = "captureSystemAudio"
        static let hotKeys = "hotKeys"
        static let seenHotKeyActions = "seenHotKeyActions"
        static let instantReplayEnabled = "instantReplayEnabled"
        static let replayDuration = "replayDuration"
        static let openVideoAfterRecording = "openVideoAfterRecording"
        static let autoRedactEnabled = "autoRedactEnabled"
        static let redactionCategories = "redactionCategories"
        static let redactionKeywords = "redactionKeywords"
    }

    @ObservationIgnored private let defaults = UserDefaults.standard

    var afterCapture: AfterCaptureAction {
        didSet { defaults.set(afterCapture.rawValue, forKey: Keys.afterCapture) }
    }
    var imageFormat: ImageFormat {
        didSet { defaults.set(imageFormat.rawValue, forKey: Keys.imageFormat) }
    }
    var saveFolderPath: String {
        didSet { defaults.set(saveFolderPath, forKey: Keys.saveFolderPath) }
    }
    var playSound: Bool {
        didSet { defaults.set(playSound, forKey: Keys.playSound) }
    }
    var closeEditorAfterExport: Bool {
        didSet { defaults.set(closeEditorAfterExport, forKey: Keys.closeEditorAfterExport) }
    }
    var videoFPS: Int {
        didSet { defaults.set(videoFPS, forKey: Keys.videoFPS) }
    }
    var showCursor: Bool {
        didSet { defaults.set(showCursor, forKey: Keys.showCursor) }
    }
    var showMouseClicks: Bool {
        didSet { defaults.set(showMouseClicks, forKey: Keys.showMouseClicks) }
    }
    var captureSystemAudio: Bool {
        didSet { defaults.set(captureSystemAudio, forKey: Keys.captureSystemAudio) }
    }
    var hotKeys: [HotKeyAction: KeyCombo] {
        didSet {
            if let data = try? JSONEncoder().encode(hotKeys) {
                defaults.set(data, forKey: Keys.hotKeys)
            }
            HotKeyManager.shared.register(hotKeys)
        }
    }

    var instantReplayEnabled: Bool {
        didSet {
            defaults.set(instantReplayEnabled, forKey: Keys.instantReplayEnabled)
            Task { await AppModel.shared.updateInstantReplay() }
        }
    }
    /// Seconds kept in the rolling buffer (ScreenCaptureKit allows up to 15).
    var replayDuration: Int {
        didSet { defaults.set(replayDuration, forKey: Keys.replayDuration) }
    }
    var openVideoAfterRecording: Bool {
        didSet { defaults.set(openVideoAfterRecording, forKey: Keys.openVideoAfterRecording) }
    }
    var autoRedactEnabled: Bool {
        didSet { defaults.set(autoRedactEnabled, forKey: Keys.autoRedactEnabled) }
    }
    var redactionCategories: Set<RedactionCategory> {
        didSet { defaults.set(redactionCategories.map(\.rawValue), forKey: Keys.redactionCategories) }
    }
    /// Comma-separated words; the text after them (e.g. "Password: xxx") gets blurred.
    var redactionKeywords: String {
        didSet { defaults.set(redactionKeywords, forKey: Keys.redactionKeywords) }
    }

    var redactionKeywordList: [String] {
        redactionKeywords
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var saveFolderURL: URL {
        URL(fileURLWithPath: (saveFolderPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    private init() {
        let d = UserDefaults.standard
        afterCapture = AfterCaptureAction(rawValue: d.string(forKey: Keys.afterCapture) ?? "") ?? .openEditor
        imageFormat = ImageFormat(rawValue: d.string(forKey: Keys.imageFormat) ?? "") ?? .png
        saveFolderPath = d.string(forKey: Keys.saveFolderPath) ?? "~/Pictures/TesterCap"
        playSound = d.object(forKey: Keys.playSound) as? Bool ?? true
        closeEditorAfterExport = d.object(forKey: Keys.closeEditorAfterExport) as? Bool ?? false
        videoFPS = d.object(forKey: Keys.videoFPS) as? Int ?? 30
        showCursor = d.object(forKey: Keys.showCursor) as? Bool ?? true
        showMouseClicks = d.object(forKey: Keys.showMouseClicks) as? Bool ?? true
        captureSystemAudio = d.object(forKey: Keys.captureSystemAudio) as? Bool ?? false
        instantReplayEnabled = d.object(forKey: Keys.instantReplayEnabled) as? Bool ?? false
        replayDuration = d.object(forKey: Keys.replayDuration) as? Int ?? 15
        openVideoAfterRecording = d.object(forKey: Keys.openVideoAfterRecording) as? Bool ?? true
        autoRedactEnabled = d.object(forKey: Keys.autoRedactEnabled) as? Bool ?? true
        if let stored = d.stringArray(forKey: Keys.redactionCategories) {
            redactionCategories = Set(stored.compactMap(RedactionCategory.init(rawValue:)))
        } else {
            redactionCategories = RedactionCategory.defaults
        }
        redactionKeywords = d.string(forKey: Keys.redactionKeywords) ?? "password, รหัสผ่าน, token, otp"

        if let data = d.data(forKey: Keys.hotKeys),
           let stored = try? JSONDecoder().decode([HotKeyAction: KeyCombo].self, from: data) {
            // Give actions added in newer versions their default shortcut, unless it's already taken.
            var map = stored
            let seen = Set(d.stringArray(forKey: Keys.seenHotKeyActions) ?? HotKeyAction.allCases.filter { stored[$0] != nil }.map(\.rawValue))
            for action in HotKeyAction.allCases where !seen.contains(action.rawValue) && map[action] == nil {
                if !map.values.contains(action.defaultCombo) { map[action] = action.defaultCombo }
            }
            hotKeys = map
        } else {
            hotKeys = Self.defaultHotKeys
        }
        d.set(HotKeyAction.allCases.map(\.rawValue), forKey: Keys.seenHotKeyActions)
    }

    static var defaultHotKeys: [HotKeyAction: KeyCombo] {
        Dictionary(uniqueKeysWithValues: HotKeyAction.allCases.map { ($0, $0.defaultCombo) })
    }

    /// Assigns a shortcut, removing it from any other action that already used it.
    func setHotKey(_ combo: KeyCombo?, for action: HotKeyAction) {
        var map = hotKeys
        if let combo {
            for (other, existing) in map where existing == combo && other != action {
                map[other] = nil
            }
        }
        map[action] = combo
        hotKeys = map
    }

    func resetHotKeys() {
        hotKeys = Self.defaultHotKeys
    }
}
