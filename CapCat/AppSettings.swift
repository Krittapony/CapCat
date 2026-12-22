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
    case stepRecorder
    /// Pause / resume the running video recording. Kept last so existing shortcut IDs don't shift.
    case pauseRecording

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captureArea: L("จับภาพเฉพาะส่วน", "Capture Area")
        case .captureFullScreen: L("จับภาพเต็มจอ", "Capture Full Screen")
        case .capturePreviousArea: L("จับภาพพื้นที่เดิม", "Capture Previous Area")
        case .captureText: L("คัดลอกข้อความจากจอ", "Copy Text from Screen")
        case .recordArea: L("อัดวิดีโอเฉพาะส่วน", "Record Area")
        case .recordFullScreen: L("อัดวิดีโอเต็มจอ", "Record Full Screen")
        case .saveReplay: L("เก็บคลิปย้อนหลัง", "Save Replay Clip")
        case .stepRecorder: L("บันทึกขั้นตอน", "Step Recorder")
        case .pauseRecording: L("พัก / อัดต่อ วิดีโอ", "Pause / Resume Recording")
        }
    }

    /// Short label for the sidebar, where the group header already says Capture / Video.
    var shortTitle: String {
        switch self {
        case .captureArea: title
        case .captureFullScreen: L("เต็มจอ", "Full Screen")
        case .capturePreviousArea: L("พื้นที่เดิม", "Last Area")
        case .captureText: L("คัดลอกข้อความ", "Copy Text")
        case .recordArea: L("อัดเฉพาะส่วน", "Record Area")
        case .recordFullScreen: L("อัดเต็มจอ", "Record Screen")
        case .saveReplay: L("เก็บย้อนหลัง", "Save Replay")
        case .stepRecorder: L("บันทึกขั้นตอน", "Step Recorder")
        case .pauseRecording: L("พัก / อัดต่อ", "Pause / Resume")
        }
    }

    var subtitle: String {
        switch self {
        case .captureArea: L("ลากเลือกพื้นที่ หรือคลิกหน้าต่าง", "Drag an area or click a window")
        case .captureFullScreen: L("จอที่เมาส์อยู่", "The screen under the mouse")
        case .capturePreviousArea: L("จับพื้นที่เดิมซ้ำ", "Repeat the last area")
        case .captureText: L("คัดลอกข้อความในพื้นที่ที่เลือก", "Copy the text in an area")
        case .recordArea: L("เลือกพื้นที่แล้วอัด", "Pick an area and record")
        case .recordFullScreen: L("กดซ้ำเพื่อหยุด", "Press again to stop")
        case .saveReplay: L("เก็บวิดีโอวินาทีล่าสุด", "Save the last few seconds")
        case .stepRecorder: L("คลิกที่ไหนก็จับภาพให้ เรียงเป็นขั้นตอน", "Every click becomes a numbered screenshot")
        case .pauseRecording: L("ใช้ได้ระหว่างอัดวิดีโอ", "Works while a video is recording")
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
        case .stepRecorder: "cursorarrow.click.2"
        case .pauseRecording: "pause.circle"
        }
    }

    var tint: Color {
        switch self {
        case .recordArea, .recordFullScreen, .pauseRecording: Brand.recording
        case .saveReplay: Brand.secondary
        default: Brand.primary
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
        case .stepRecorder: keyCode = kVK_ANSI_8
        case .pauseRecording: keyCode = kVK_ANSI_9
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

/// Output resolution for screen recordings and Instant Replay: Ultra High / High / Medium.
enum VideoResolution: String, CaseIterable, Identifiable {
    /// Full Retina pixels (sharpest, biggest files).
    case native
    /// Fit inside 1920×1080.
    case p1080
    /// Fit inside 1280×720.
    case p720

    var id: String { rawValue }

    /// Older builds had a "standard (1x)" option; it maps to High.
    init?(stored: String) {
        if stored == "standard" { self = .p1080 } else { self.init(rawValue: stored) }
    }

    var title: String {
        switch self {
        case .native: L("Ultra High (Retina เต็ม คมสุด ไฟล์ใหญ่)", "Ultra High (full Retina, sharpest, largest)")
        case .p1080: L("High (ไม่เกิน 1080p)", "High (up to 1080p)")
        case .p720: L("Medium (ไม่เกิน 720p ไฟล์เล็ก)", "Medium (up to 720p, smallest)")
        }
    }

    /// Even pixel size (H.264 needs even numbers) for an area of `points` on a screen with `scale`.
    /// Never upscales and always keeps the aspect ratio.
    func pixelSize(for points: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        let full = CGSize(width: points.width * scale, height: points.height * scale)
        let target: CGSize
        switch self {
        case .native: target = full
        case .p1080: target = Self.fit(full, in: CGSize(width: 1920, height: 1080))
        case .p720: target = Self.fit(full, in: CGSize(width: 1280, height: 720))
        }
        return (evenDimension(target.width), evenDimension(target.height))
    }

    private static func fit(_ size: CGSize, in box: CGSize) -> CGSize {
        // Portrait areas: compare against the box turned sideways so tall areas aren't over-shrunk.
        let bounds = size.width >= size.height ? box : CGSize(width: box.height, height: box.width)
        let ratio = min(1, bounds.width / max(size.width, 1), bounds.height / max(size.height, 1))
        return CGSize(width: size.width * ratio, height: size.height * ratio)
    }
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
        case .openEditor: L("เปิด Editor", "Open Editor")
        case .copy: L("Copy ทันที", "Copy immediately")
        case .save: L("Save ทันที", "Save immediately")
        case .copyAndSave: L("Copy และ Save ทันที", "Copy and save immediately")
        }
    }
}

/// What the step recorder captures on each click.
enum StepCaptureScope: String, CaseIterable, Identifiable {
    case window, screen, area

    var id: String { rawValue }
    var title: String {
        switch self {
        case .window: L("หน้าต่างที่คลิก", "Clicked window")
        case .screen: L("ทั้งจอ", "Full screen")
        case .area: L("พื้นที่ที่เลือกตอนเริ่ม", "Area chosen at start")
        }
    }
}

/// When the step recorder takes the picture relative to the click.
enum StepCaptureTiming: String, CaseIterable, Identifiable {
    case onClick, afterClick, both

    var id: String { rawValue }
    var title: String {
        switch self {
        case .onClick: L("ตอนกด (เห็นว่ากดอะไร)", "On click (what was clicked)")
        case .afterClick: L("หลังกด 0.6 วิ (เห็นผลลัพธ์)", "0.6s after (the result)")
        case .both: L("ทั้งสองแบบ", "Both")
        }
    }
}

/// Light keeps the orange-and-white look everywhere; System follows macOS.
enum AppAppearance: String, CaseIterable, Identifiable {
    case light, system, dark

    var id: String { rawValue }
    var title: String {
        switch self {
        case .light: L("สว่าง (ส้ม-ขาว)", "Light (orange & white)")
        case .system: L("ตามระบบ", "System")
        case .dark: L("มืด", "Dark")
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .light: NSAppearance(named: .aqua)
        case .system: nil
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case thai = "th"
    case english = "en"

    var id: String { rawValue }
    var title: String { self == .thai ? "ไทย" : "English" }
}

/// Sound played when a capture is taken or saved.
enum CaptureSound: String, CaseIterable, Identifiable {
    case cat
    case shutter
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cat: L("เสียงแมว 🐱", "Cat meow 🐱")
        case .shutter: L("ชัตเตอร์กล้อง", "Camera shutter")
        case .off: L("ปิดเสียง", "Off")
        }
    }
}

/// Keys that close the image editor / video player without saving.
enum EditorCloseKey: String, CaseIterable, Identifiable {
    case tilde
    case backspace
    case escape

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tilde: "~"
        case .backspace: L("⌫ Backspace (เมื่อไม่ได้เลือกอะไร)", "⌫ Backspace (when nothing is selected)")
        case .escape: L("Esc (เมื่อไม่ได้เลือกอะไร)", "Esc (when nothing is selected)")
        }
    }

    var symbol: String {
        switch self {
        case .tilde: "~"
        case .backspace: "⌫"
        case .escape: "esc"
        }
    }

    static let defaults: Set<EditorCloseKey> = [.tilde, .backspace]
}

enum ImageFormat: String, CaseIterable, Identifiable {
    case png
    case jpeg

    var id: String { rawValue }
    var title: String { self == .png ? "PNG" : "JPEG" }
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
        static let captureSound = "captureSound"
        static let language = "appLanguage"
        static let appearance = "appAppearance"
        static let stepScope = "stepScope"
        static let ocrDetailed = "ocrDetailed"
        static let stepTiming = "stepTiming"
        static let stepShowClicks = "stepShowClicks"
        static let fileNamePattern = "fileNamePattern"
        static let browserFolder = "browserFolder"
        static let browserFilter = "browserFilter"
        static let browserSort = "browserSort"
        static let browserViewMode = "browserViewMode"
        static let editorCloseKeys = "editorCloseKeys"
        static let closeEditorAfterExport = "closeEditorAfterExport"
        static let autoSelectWindow = "autoSelectWindow"
        static let showDockIcon = "showDockIcon"
        static let videoFPS = "videoFPS"
        static let videoResolution = "videoResolution"
        static let showCursor = "showCursor"
        static let showMouseClicks = "showMouseClicks"
        static let captureSystemAudio = "captureSystemAudio"
        static let hotKeys = "hotKeys"
        static let seenHotKeyActions = "seenHotKeyActions"
        static let instantReplayEnabled = "instantReplayEnabled"
        static let replayDuration = "replayDuration"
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
    /// Language correction in OCR: a bit more accurate for Thai prose, but ~15× slower.
    var ocrDetailed: Bool {
        didSet { defaults.set(ocrDetailed, forKey: Keys.ocrDetailed) }
    }
    var stepScope: StepCaptureScope {
        didSet { defaults.set(stepScope.rawValue, forKey: Keys.stepScope) }
    }
    var stepTiming: StepCaptureTiming {
        didSet { defaults.set(stepTiming.rawValue, forKey: Keys.stepTiming) }
    }
    /// Draw a numbered orange marker where the user clicked.
    var stepShowClicks: Bool {
        didSet { defaults.set(stepShowClicks, forKey: Keys.stepShowClicks) }
    }

    var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            applyAppearance()
        }
    }

    /// Applies to every CapCat window, including the editor and video player.
    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }

    var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Keys.language)
            Lang.isEnglish = language == .english
        }
    }
    /// Template for new file names, e.g. "{type} {date} at {time}". See `FileNaming`.
    var fileNamePattern: String {
        didSet { defaults.set(fileNamePattern, forKey: Keys.fileNamePattern) }
    }
    /// Dashboard state restored on next launch: folder (relative to the save folder), filter and sort.
    var browserFolder: String {
        didSet { defaults.set(browserFolder, forKey: Keys.browserFolder) }
    }
    var browserFilter: String {
        didSet { defaults.set(browserFilter, forKey: Keys.browserFilter) }
    }
    var browserSort: String {
        didSet { defaults.set(browserSort, forKey: Keys.browserSort) }
    }
    var browserViewMode: String {
        didSet { defaults.set(browserViewMode, forKey: Keys.browserViewMode) }
    }

    var captureSound: CaptureSound {
        didSet { defaults.set(captureSound.rawValue, forKey: Keys.captureSound) }
    }
    var editorCloseKeys: Set<EditorCloseKey> {
        didSet { defaults.set(editorCloseKeys.map(\.rawValue), forKey: Keys.editorCloseKeys) }
    }
    var closeEditorAfterExport: Bool {
        didSet { defaults.set(closeEditorAfterExport, forKey: Keys.closeEditorAfterExport) }
    }
    /// Off by default: CapCat lives in the menu bar.
    var showDockIcon: Bool {
        didSet {
            defaults.set(showDockIcon, forKey: Keys.showDockIcon)
            applyDockIconPolicy()
        }
    }

    func applyDockIconPolicy() {
        NSApp.setActivationPolicy(showDockIcon ? .regular : .accessory)
        // Switching policy deactivates the app; keep its windows in front.
        NSApp.activate()
    }

    /// Highlight the window under the mouse during area selection; a click selects it.
    var autoSelectWindow: Bool {
        didSet { defaults.set(autoSelectWindow, forKey: Keys.autoSelectWindow) }
    }
    var videoFPS: Int {
        didSet { defaults.set(videoFPS, forKey: Keys.videoFPS) }
    }
    var videoResolution: VideoResolution {
        didSet {
            defaults.set(videoResolution.rawValue, forKey: Keys.videoResolution)
            // A running Instant Replay buffer keeps its old size until restarted.
            if oldValue != videoResolution { Task { await AppModel.shared.restartInstantReplayIfNeeded() } }
        }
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

    /// Close keys in display order, for showing next to "Cancel" / "Close" buttons.
    var closeKeySymbols: [String] {
        EditorCloseKey.allCases.filter(editorCloseKeys.contains).map(\.symbol)
    }

    var saveFolderURL: URL {
        URL(fileURLWithPath: (saveFolderPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// Up to 1.3.1 the app had a placeholder bundle ID, and macOS stores settings per ID.
    /// Copies them over once, before anything reads them; the old ones are left alone.
    private static func importSettingsFromOldAppID(into d: UserDefaults) {
        let doneKey = "importedOldAppIDSettings"
        guard !d.bool(forKey: doneKey) else { return }
        let current = Bundle.main.bundleIdentifier.flatMap { d.persistentDomain(forName: $0) } ?? [:]
        for (key, value) in d.persistentDomain(forName: "devplaceholder.HX0WIRM6.CapCat") ?? [:] where current[key] == nil {
            d.set(value, forKey: key)
        }
        d.set(true, forKey: doneKey)
    }

    private init() {
        let d = UserDefaults.standard
        Self.importSettingsFromOldAppID(into: d)
        afterCapture = AfterCaptureAction(rawValue: d.string(forKey: Keys.afterCapture) ?? "") ?? .openEditor
        imageFormat = ImageFormat(rawValue: d.string(forKey: Keys.imageFormat) ?? "") ?? .png
        saveFolderPath = d.string(forKey: Keys.saveFolderPath) ?? "~/Pictures/CapCat"
        appearance = AppAppearance(rawValue: d.string(forKey: Keys.appearance) ?? "") ?? .light
        ocrDetailed = d.object(forKey: Keys.ocrDetailed) as? Bool ?? false
        stepScope = StepCaptureScope(rawValue: d.string(forKey: Keys.stepScope) ?? "") ?? .window
        stepTiming = StepCaptureTiming(rawValue: d.string(forKey: Keys.stepTiming) ?? "") ?? .onClick
        stepShowClicks = d.object(forKey: Keys.stepShowClicks) as? Bool ?? true
        let storedLanguage = AppLanguage(rawValue: d.string(forKey: Keys.language) ?? "") ?? .thai
        language = storedLanguage
        Lang.isEnglish = storedLanguage == .english
        fileNamePattern = d.string(forKey: Keys.fileNamePattern) ?? FileNaming.defaultPattern
        browserFolder = d.string(forKey: Keys.browserFolder) ?? ""
        browserFilter = d.string(forKey: Keys.browserFilter) ?? ""
        browserSort = d.string(forKey: Keys.browserSort) ?? ""
        browserViewMode = d.string(forKey: Keys.browserViewMode) ?? ""
        if let stored = d.string(forKey: Keys.captureSound), let sound = CaptureSound(rawValue: stored) {
            captureSound = sound
        } else {
            // Carry over the old on/off switch.
            captureSound = (d.object(forKey: Keys.playSound) as? Bool ?? true) ? .cat : .off
        }
        if let stored = d.stringArray(forKey: Keys.editorCloseKeys) {
            editorCloseKeys = Set(stored.compactMap(EditorCloseKey.init(rawValue:)))
        } else {
            editorCloseKeys = EditorCloseKey.defaults
        }
        closeEditorAfterExport = d.object(forKey: Keys.closeEditorAfterExport) as? Bool ?? false
        autoSelectWindow = d.object(forKey: Keys.autoSelectWindow) as? Bool ?? true
        showDockIcon = d.object(forKey: Keys.showDockIcon) as? Bool ?? false
        videoFPS = d.object(forKey: Keys.videoFPS) as? Int ?? 30
        videoResolution = VideoResolution(stored: d.string(forKey: Keys.videoResolution) ?? "") ?? .native
        showCursor = d.object(forKey: Keys.showCursor) as? Bool ?? true
        showMouseClicks = d.object(forKey: Keys.showMouseClicks) as? Bool ?? true
        captureSystemAudio = d.object(forKey: Keys.captureSystemAudio) as? Bool ?? false
        instantReplayEnabled = d.object(forKey: Keys.instantReplayEnabled) as? Bool ?? false
        replayDuration = d.object(forKey: Keys.replayDuration) as? Int ?? 15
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
