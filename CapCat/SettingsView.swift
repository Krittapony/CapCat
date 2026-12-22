import SwiftUI
import Carbon.HIToolbox

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab(L("ทั่วไป", "General"), systemImage: "gearshape") {
                GeneralSettingsView()
            }
            Tab(L("ไฟล์", "Files"), systemImage: "folder") {
                FileSettingsView()
            }
            Tab(L("ปุ่มลัด", "Shortcuts"), systemImage: "keyboard") {
                HotKeySettingsView()
            }
            Tab(L("วิดีโอ", "Video"), systemImage: "video") {
                VideoSettingsView()
            }
            Tab(L("ความเป็นส่วนตัว", "Privacy"), systemImage: "eye.slash") {
                PrivacySettingsView()
            }
            Tab("Sponsors", systemImage: "heart") {
                SupportSettingsView()
            }
        }
        .frame(width: 580)
    }
}

private struct GeneralSettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section {
                Picker(L("ภาษา", "Language"), selection: $settings.language) {
                    ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker(L("ธีม", "Appearance"), selection: $settings.appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                }
            }

            Section(L("หลังจับภาพ", "After Capture")) {
                Picker(L("ทำอะไรต่อ", "Then"), selection: $settings.afterCapture) {
                    ForEach(AfterCaptureAction.allCases) { Text($0.title).tag($0) }
                }
                Toggle(L("ปิด Editor อัตโนมัติหลัง Copy / Save", "Close editor after Copy / Save"), isOn: $settings.closeEditorAfterExport)
                Toggle(L("เลือกหน้าต่างอัตโนมัติ", "Auto-select windows"), isOn: $settings.autoSelectWindow)
                Toggle(isOn: $settings.ocrDetailed) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("อ่านข้อความแบบละเอียด", "Detailed text recognition"))
                        Text(L("แก้คำผิดภาษาไทยได้ดีขึ้น แต่ช้ากว่ามาก (เกือบ 20 วินาทีต่อหน้าจอ)",
                               "Fixes more Thai spelling, but much slower (up to ~20s per screen)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Picker(L("เสียงตอนจับภาพ / Save", "Capture / save sound"), selection: $settings.captureSound) {
                    ForEach(CaptureSound.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: settings.captureSound) { CaptureSoundPlayer.play(.capture) }
                Toggle(L("แสดงไอคอนใน Dock", "Show Dock icon"), isOn: $settings.showDockIcon)
            }

            Section {
                Picker(L("จับภาพส่วนไหน", "Capture"), selection: $settings.stepScope) {
                    ForEach(StepCaptureScope.allCases) { Text($0.title).tag($0) }
                }
                Picker(L("จับภาพตอนไหน", "When"), selection: $settings.stepTiming) {
                    ForEach(StepCaptureTiming.allCases) { Text($0.title).tag($0) }
                }
                Toggle(L("แสดงจุดที่คลิกพร้อมเลขขั้นตอน", "Mark clicks with step numbers"), isOn: $settings.stepShowClicks)
            } header: {
                Text(L("บันทึกขั้นตอน", "Step Recorder"))
            }

            Section {
                ForEach(EditorCloseKey.allCases) { key in
                    Toggle(key.title, isOn: closeKeyBinding(key))
                }
            } header: {
                Text(L("ปุ่มปิด Editor / วิดีโอ (ไม่บันทึก)", "Close editor / video without saving"))
            }

            UpdateSettingsSection()
        }
        .formStyle(.grouped)
        .frame(height: 560)
    }

    private func closeKeyBinding(_ key: EditorCloseKey) -> Binding<Bool> {
        Binding(
            get: { settings.editorCloseKeys.contains(key) },
            set: { isOn in
                if isOn {
                    settings.editorCloseKeys.insert(key)
                } else {
                    settings.editorCloseKeys.remove(key)
                }
            }
        )
    }
}

private struct FileSettingsView: View {
    @Bindable private var settings = AppSettings.shared

    private var preview: String {
        FileNaming.baseName(pattern: settings.fileNamePattern, type: "Screenshot", app: "Safari", number: 7)
            + "." + settings.imageFormat.fileExtension
    }

    var body: some View {
        Form {
            Section(L("ตำแหน่งบันทึก", "Save Location")) {
                LabeledContent(L("โฟลเดอร์", "Folder")) {
                    HStack {
                        Text(settings.saveFolderPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button(L("เปลี่ยน…", "Change…"), action: chooseFolder)
                        Button { NSWorkspace.shared.open(settings.saveFolderURL) } label: { Image(systemName: "folder") }
                            .help(L("เปิดใน Finder", "Open in Finder"))
                    }
                }
                Picker(L("รูปแบบภาพ", "Image format"), selection: $settings.imageFormat) {
                    ForEach(ImageFormat.allCases) { Text($0.title).tag($0) }
                }
            }

            Section {
                TextField(L("รูปแบบ", "Pattern"), text: $settings.fileNamePattern, prompt: Text(FileNaming.defaultPattern))
                    .font(.system(.body, design: .monospaced))
                HStack(spacing: 6) {
                    ForEach(FileNaming.tokens, id: \.token) { token in
                        Button {
                            settings.fileNamePattern += (settings.fileNamePattern.hasSuffix(" ") || settings.fileNamePattern.isEmpty ? "" : " ") + token.token
                        } label: {
                            Text(L(token.thai, token.english))
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(token.token)
                    }
                }
                Menu(L("รูปแบบสำเร็จรูป", "Presets")) {
                    ForEach(FileNaming.presets, id: \.self) { preset in
                        Button(preset) { settings.fileNamePattern = preset }
                    }
                }
                .fixedSize()
                LabeledContent(L("ตัวอย่าง", "Example")) {
                    Text(preview)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(Brand.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } header: {
                Text(L("รูปแบบชื่อไฟล์", "File Name Pattern"))
            } footer: {
                Text(L("{type} ประเภท   {date} วันที่   {time} เวลา   {app} แอปที่ใช้อยู่ตอนจับภาพ   {n} ลำดับ",
                       "{type} type, {date} date, {time} time, {app} app in front when capturing, {n} number"))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 440)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.saveFolderURL
        panel.prompt = L("เลือก", "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.saveFolderPath = (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
        FileBrowser.shared.resetToRoot()
        AppModel.shared.reloadRecents()
    }
}

private struct HotKeySettingsView: View {
    private var settings: AppSettings { .shared }

    var body: some View {
        Form {
            Section {
                ForEach(HotKeyAction.allCases) { action in
                    LabeledContent {
                        HotKeyRecorder(action: action)
                    } label: {
                        Label {
                            Text(action.title)
                        } icon: {
                            Image(systemName: action.symbol).foregroundStyle(action.tint)
                        }
                    }
                }
            } footer: {
                Text(L("คลิกแล้วกดคีย์ที่ต้องการ (ต้องมี ⌘ ⌥ หรือ ⌃)", "Click, then press the keys (must include ⌘ ⌥ or ⌃)"))
                    .foregroundStyle(.secondary)
            }

            Section {
                Button(L("คืนค่าเริ่มต้น (⌥⇧1 ถึง ⌥⇧9)", "Restore Defaults (⌥⇧1 to ⌥⇧9)")) { settings.resetHotKeys() }
            }
        }
        .formStyle(.grouped)
        .frame(height: 460)
    }
}

private struct VideoSettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section(L("วิดีโอ", "Video")) {
                Picker(L("ความละเอียด", "Resolution"), selection: $settings.videoResolution) {
                    ForEach(VideoResolution.allCases) { Text($0.title).tag($0) }
                }
                if let screen = NSScreen.main {
                    let size = settings.videoResolution.pixelSize(for: screen.frame.size, scale: screen.backingScaleFactor)
                    LabeledContent(L("อัดเต็มจอนี้จะได้", "Full screen on this display")) {
                        Text("\(size.width) × \(size.height) px")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Picker(L("เฟรมเรต", "Frame rate"), selection: $settings.videoFPS) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
                Toggle(L("แสดงเคอร์เซอร์", "Show cursor"), isOn: $settings.showCursor)
                Toggle(L("แสดงจุดที่คลิก", "Show clicks"), isOn: $settings.showMouseClicks)
                Toggle(L("อัดเสียงระบบ", "Record system audio"), isOn: $settings.captureSystemAudio)
            }

            Section {
                Toggle(L("เปิด Instant Replay", "Enable Instant Replay"), isOn: $settings.instantReplayEnabled)
                    .disabled(!ReplayBuffer.isSupported)
                Picker(L("ความยาวคลิปย้อนหลัง", "Replay length"), selection: $settings.replayDuration) {
                    Text(L("5 วินาที", "5 seconds")).tag(5)
                    Text(L("10 วินาที", "10 seconds")).tag(10)
                    Text(L("15 วินาที", "15 seconds")).tag(15)
                }
            } header: {
                Text("Instant Replay")
            }
        }
        .formStyle(.grouped)
        .frame(height: 460)
    }
}

private struct PrivacySettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section {
                Toggle(L("เบลอข้อมูลสำคัญอัตโนมัติ", "Auto-blur sensitive data"), isOn: $settings.autoRedactEnabled)
            }

            Section(L("ประเภทข้อมูลที่จะเบลอ", "What to blur")) {
                ForEach(RedactionCategory.allCases) { category in
                    Toggle(isOn: binding(for: category)) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(category.title)
                            Text(category.example)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                TextField(L("คำสำคัญ", "Keywords"), text: $settings.redactionKeywords, prompt: Text("password, token, otp"))
                    .disabled(!settings.redactionCategories.contains(.keyword))
            } header: {
                Text(L("คำสำคัญ (คั่นด้วย ,)", "Keywords (comma separated)"))
            } footer: {
                Text(L("เช่น Password: abc123 → เบลอ abc123", "e.g. Password: abc123 → blurs abc123"))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
    }

    private func binding(for category: RedactionCategory) -> Binding<Bool> {
        Binding(
            get: { settings.redactionCategories.contains(category) },
            set: { isOn in
                if isOn {
                    settings.redactionCategories.insert(category)
                } else {
                    settings.redactionCategories.remove(category)
                }
            }
        )
    }
}

/// Click, then press a key combination to assign a global shortcut.
struct HotKeyRecorder: View {
    let action: HotKeyAction

    @State private var isRecording = false
    @State private var monitor: Any?

    private var settings: AppSettings { .shared }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggle) {
                Text(isRecording ? L("กดปุ่มลัด…", "Press keys…") : settings.hotKeys[action]?.displayString ?? L("ไม่ได้ตั้ง", "None"))
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(isRecording ? Color.accentColor : .primary)
                    .frame(minWidth: 110)
            }
            .buttonStyle(.bordered)

            if !isRecording && settings.hotKeys[action] != nil && HotKeyManager.shared.failedActions.contains(action) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(L("ปุ่มนี้ถูกระบบหรือแอปอื่นใช้อยู่ กดตั้งปุ่มใหม่", "This shortcut is taken by macOS or another app. Pick another one"))
            }

            Button {
                settings.setHotKey(nil, for: action)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .help(L("ลบปุ่มลัด", "Remove shortcut"))
            .opacity(settings.hotKeys[action] == nil ? 0 : 1)
        }
        .onDisappear(perform: stop)
    }

    private func toggle() {
        isRecording ? stop() : start()
    }

    private func start() {
        isRecording = true
        // Disable global shortcuts so pressing an existing combo doesn't fire it.
        HotKeyManager.shared.unregisterAll()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch Int(event.keyCode) {
            case kVK_Escape:
                stop()
            case kVK_Delete, kVK_ForwardDelete:
                settings.setHotKey(nil, for: action)
                stop()
            default:
                let combo = KeyCombo(event: event)
                if combo.isValidGlobalShortcut {
                    settings.setHotKey(combo, for: action)
                    stop()
                } else {
                    NSSound.beep()
                }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard isRecording else { return }
        isRecording = false
        HotKeyManager.shared.register(settings.hotKeys)
    }
}

private struct UpdateSettingsSection: View {
    private let updater = UpdateController.shared
    @State private var autoCheck = UpdateController.shared.automaticallyChecksForUpdates

    var body: some View {
        Section(L("อัปเดต", "Updates")) {
            LabeledContent(L("เวอร์ชันปัจจุบัน", "Current version")) {
                Text(updater.currentVersionLabel)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if updater.isAvailable {
                Toggle(
                    L("ตรวจหาอัปเดตอัตโนมัติ", "Automatically check for updates"),
                    isOn: Binding(
                        get: { autoCheck },
                        set: { value in
                            autoCheck = value
                            updater.automaticallyChecksForUpdates = value
                        }
                    )
                )
            }

            Button {
                updater.checkForUpdates()
            } label: {
                Label(
                    L("ตรวจหาอัปเดต…", "Check for Updates…"),
                    systemImage: "arrow.triangle.2.circlepath"
                )
            }
            .disabled(updater.isAvailable && !updater.canCheckForUpdates)
        }
    }
}


/// "Sponsors" tab: GitHub Sponsors link + PromptPay QR (asset "PromptPayQR", shown only once added).
private struct SupportSettingsView: View {
    private static let sponsorsURL = URL(string: "https://github.com/sponsors/Krittapony")!

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image("AppLogo")
                        .resizable()
                        .frame(width: 56, height: 56)
                    Text(L("Sponsors CapCat", "Sponsor CapCat"))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(L("CapCat ใช้ฟรี ถ้าช่วยให้งานทดสอบง่ายขึ้น เลี้ยงกาแฟคนทำได้ที่นี่",
                           "CapCat is free. If it makes your testing easier, you can buy the maker a coffee here."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }

            Section("GitHub Sponsors") {
                Button {
                    NSWorkspace.shared.open(Self.sponsorsURL)
                } label: {
                    Label(L("สนับสนุนผ่าน GitHub Sponsors", "Sponsor on GitHub"), systemImage: "heart.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.primary)
            }

            Section(L("PromptPay (โอนจากแอปธนาคาร)", "PromptPay (Thai bank apps)")) {
                if let qr = NSImage(named: "PromptPayQR") {
                    HStack {
                        Spacer()
                        // The bank's whole QR card (portrait), shown at a size a phone camera can scan.
                        Image(nsImage: qr)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(height: 340)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        Spacer()
                    }
                    Text(L("สแกนด้วยแอปธนาคารเพื่อโอนเงิน", "Scan with any Thai bank app"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                } else {
                    Text(L("ยังไม่ได้ใส่ QR", "QR not added yet"))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 640)
    }
}
