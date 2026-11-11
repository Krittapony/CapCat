import SwiftUI
import Carbon.HIToolbox

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("ทั่วไป", systemImage: "gearshape") {
                GeneralSettingsView()
            }
            Tab("ปุ่มลัด", systemImage: "keyboard") {
                HotKeySettingsView()
            }
            Tab("วิดีโอ", systemImage: "video") {
                VideoSettingsView()
            }
            Tab("ความเป็นส่วนตัว", systemImage: "eye.slash") {
                PrivacySettingsView()
            }
        }
        .frame(width: 560)
    }
}

private struct GeneralSettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section("หลังจับภาพ") {
                Picker("ทำอะไรต่อ", selection: $settings.afterCapture) {
                    ForEach(AfterCaptureAction.allCases) { Text($0.title).tag($0) }
                }
                Toggle("ปิด Editor อัตโนมัติหลัง Copy / Save", isOn: $settings.closeEditorAfterExport)
                Toggle("เล่นเสียงชัตเตอร์", isOn: $settings.playSound)
            }

            Section("การบันทึกไฟล์") {
                Picker("รูปแบบภาพ", selection: $settings.imageFormat) {
                    ForEach(ImageFormat.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("โฟลเดอร์") {
                    HStack {
                        Text(settings.saveFolderPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("เปลี่ยน…", action: chooseFolder)
                        Button { AppModel.shared.openSaveFolder() } label: { Image(systemName: "folder") }
                            .help("เปิดใน Finder")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 360)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.saveFolderURL
        panel.prompt = "เลือก"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.saveFolderPath = (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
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
                Text("คลิกช่องปุ่มลัด แล้วกดคีย์ผสมที่ต้องการ (ต้องมี ⌘ ⌥ หรือ ⌃) • Esc = ยกเลิก • ⌫ = ลบ\nปุ่มลัดใช้ได้ทุกที่ แม้ TesterCap จะไม่ได้อยู่ด้านหน้า")
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("คืนค่าเริ่มต้น (⌥⇧1 – ⌥⇧7)") { settings.resetHotKeys() }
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
            Section("วิดีโอ") {
                Picker("เฟรมเรต", selection: $settings.videoFPS) {
                    Text("30 fps (ไฟล์เล็ก)").tag(30)
                    Text("60 fps (ลื่นไหล)").tag(60)
                }
                Toggle("แสดงเคอร์เซอร์", isOn: $settings.showCursor)
                Toggle("แสดงจุดที่คลิก (ช่วยให้ dev เห็นขั้นตอน)", isOn: $settings.showMouseClicks)
                Toggle("อัดเสียงระบบ", isOn: $settings.captureSystemAudio)
                Toggle("เปิดวิดีโอในแอปทันทีหลังอัดเสร็จ (ตัดต่อได้)", isOn: $settings.openVideoAfterRecording)
            }

            Section {
                Toggle("เปิด Instant Replay", isOn: $settings.instantReplayEnabled)
                    .disabled(!ReplayBuffer.isSupported)
                Picker("ความยาวคลิปย้อนหลัง", selection: $settings.replayDuration) {
                    Text("5 วินาที").tag(5)
                    Text("10 วินาที").tag(10)
                    Text("15 วินาที").tag(15)
                }
            } header: {
                Text("Instant Replay")
            } footer: {
                Text("เก็บภาพจอหลักย้อนหลังไว้ในหน่วยความจำตลอดเวลา (ไม่เขียนลงดิสก์) เมื่อเจอบั๊กกด \(settings.hotKeys[.saveReplay]?.displayString ?? "ปุ่มลัด") เพื่อบันทึกเหตุการณ์ที่เพิ่งเกิดขึ้น • ใช้ทรัพยากรเครื่องเพิ่มเล็กน้อย")
                    .foregroundStyle(.secondary)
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
                Toggle("เบลอข้อมูลสำคัญอัตโนมัติทุกครั้งที่จับภาพ", isOn: $settings.autoRedactEnabled)
            } footer: {
                Text("ใช้ OCR ในเครื่องเพื่อหาข้อมูลส่วนตัวแล้วเบลอให้ก่อน Copy/Save • ใน Editor สามารถย้าย ลบ หรือ ⌘Z ยกเลิกได้ • กดปุ่ม 👁 ใน Editor เพื่อสั่งเบลอเองได้แม้ปิดตัวเลือกนี้")
                    .foregroundStyle(.secondary)
            }

            Section("ประเภทข้อมูลที่จะเบลอ") {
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
                TextField("คำสำคัญ", text: $settings.redactionKeywords, prompt: Text("password, token, otp"))
                    .disabled(!settings.redactionCategories.contains(.keyword))
            } header: {
                Text("คำสำคัญ (คั่นด้วย ,)")
            } footer: {
                Text("ข้อความที่อยู่หลังคำเหล่านี้ในบรรทัดเดียวกันจะถูกเบลอ เช่น \"Password: abc123\" → เบลอเฉพาะ \"abc123\"")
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
                Text(isRecording ? "กดปุ่มลัด…" : settings.hotKeys[action]?.displayString ?? "ไม่ได้ตั้ง")
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(isRecording ? Color.accentColor : .primary)
                    .frame(minWidth: 110)
            }
            .buttonStyle(.bordered)

            Button {
                settings.setHotKey(nil, for: action)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .help("ลบปุ่มลัด")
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
