import SwiftUI

/// Opens the "Export Steps" window for a Step Recorder folder (one window at a time).
enum StepExportWindow {
    private static var window: NSWindow?

    /// `images`: export these hand-picked screenshots (same folder) instead of the folder's recorded steps.
    static func show(for folder: URL, images: [URL]? = nil) {
        window?.close()
        let hosting = NSHostingController(rootView: StepExportView(folder: folder, images: images) { close() })
        let window = NSWindow(contentViewController: hosting)
        window.title = images == nil ? L("Export รายงานขั้นตอน", "Export Step Report")
                                     : L("Export ภาพหน้าจอ", "Export Screenshots")
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.setContentSize(NSSize(width: 720, height: 720))
        window.minSize = NSSize(width: 560, height: 480)
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.window = window
    }

    static func close() {
        window?.close()
        window = nil
    }
}

/// Report header + a note per step, then export as Word / Excel / PDF.
private struct StepExportView: View {
    let folder: URL
    /// Hand-picked screenshots mode: nothing is written to steps.json.
    let isScreenshots: Bool
    let onClose: () -> Void

    @State private var log: StepLog
    @State private var format: StepReportFormat
    @State private var includeAfter = true
    @State private var isExporting = false
    @State private var errorText: String?

    private static let formatKey = "stepExportFormat"
    private static let testerKey = "stepExportTester"
    private static let environmentKey = "stepExportEnvironment"

    init(folder: URL, images: [URL]?, onClose: @escaping () -> Void) {
        self.folder = folder
        self.onClose = onClose
        isScreenshots = images != nil
        var log: StepLog
        if let images {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH.mm"
            log = StepLog.fromImages(images, title: "Screenshots \(formatter.string(from: .now))")
        } else {
            log = StepLog.load(from: folder)
        }
        // Tester / environment rarely change between sessions: prefill from the last export.
        let defaults = UserDefaults.standard
        if log.tester.isEmpty { log.tester = defaults.string(forKey: Self.testerKey) ?? "" }
        if log.environment.isEmpty { log.environment = defaults.string(forKey: Self.environmentKey) ?? "" }
        _log = State(initialValue: log)
        _format = State(initialValue: StepReportFormat(rawValue: defaults.string(forKey: Self.formatKey) ?? "") ?? .word)
    }

    private var hasAfterImages: Bool { log.steps.contains { $0.files.count > 1 } }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(L("ข้อมูลรายงาน", "Report")) {
                    TextField(L("ชื่อรายงาน", "Title"), text: $log.title)
                    TextField(L("Test Case / Bug ID", "Test Case / Bug ID"), text: $log.testCase, prompt: Text("TC-001, BUG-123"))
                    TextField(L("ผู้ทดสอบ", "Tester"), text: $log.tester)
                    TextField(L("Environment / Build", "Environment / Build"), text: $log.environment, prompt: Text("UAT build 1.2.3"))
                    Picker(L("ผลการทดสอบ", "Result"), selection: $log.result) {
                        ForEach(StepResult.allCases) { Text($0.title).tag($0) }
                    }
                    TextField(L("สรุป / หมายเหตุ", "Summary / notes"), text: $log.summary, axis: .vertical)
                        .lineLimit(2...5)
                }

                Section {
                    ForEach($log.steps) { $entry in
                        StepNoteRow(folder: folder, entry: $entry, isScreenshot: isScreenshots,
                                    placeholder: isScreenshots ? L("คำอธิบาย (ไม่บังคับ)", "Description (optional)")
                                                               : log.autoNote(for: entry))
                    }
                } header: {
                    Text(isScreenshots
                         ? L("ภาพ (\(log.steps.count)) เรียงตามลำดับในโฟลเดอร์ พิมพ์คำอธิบายได้", "Images (\(log.steps.count)) in folder order. Add descriptions if you like")
                         : L("ขั้นตอน (\(log.steps.count)) พิมพ์คำอธิบายแต่ละขั้น เว้นว่างได้", "Steps (\(log.steps.count)). Describe each step, or leave blank"))
                }
            }
            .formStyle(.grouped)

            Divider()
            footer
                .padding(14)
        }
        .frame(minWidth: 560, minHeight: 480)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            ChipPicker(selection: $format, options: StepReportFormat.allCases.map { ($0, $0.title) })
            if hasAfterImages {
                Toggle(L("รวมภาพหลังกด", "Include after-click images"), isOn: $includeAfter)
                    .toggleStyle(.checkbox)
            }
            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
            Spacer()
            Button(L("ปิด", "Close")) {
                if !isScreenshots { log.save(to: folder) }
                onClose()
            }
            .keyboardShortcut(.cancelAction)
            Button {
                export()
            } label: {
                if isExporting {
                    ProgressView().controlSize(.small)
                } else {
                    Label(L("Export \(format.title)", "Export \(format.title)"), systemImage: format.symbol)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Brand.primary)
            .keyboardShortcut(.defaultAction)
            .disabled(isExporting || log.steps.isEmpty)
        }
    }

    private func export() {
        isExporting = true
        errorText = nil
        if !isScreenshots { log.save(to: folder) }
        let defaults = UserDefaults.standard
        defaults.set(format.rawValue, forKey: Self.formatKey)
        defaults.set(log.tester, forKey: Self.testerKey)
        defaults.set(log.environment, forKey: Self.environmentKey)

        // Let the spinner draw before the (main-thread) export work starts.
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            do {
                let url = try StepReportExporter.export(log, folder: folder, format: format,
                                                        includeAfterImages: includeAfter || !hasAfterImages,
                                                        screenshots: isScreenshots)
                isExporting = false
                Toast.show(L("Export \(format.title) แล้ว", "Exported \(format.title)"), symbol: "checkmark.circle.fill")
                NSWorkspace.shared.activateFileViewerSelecting([url])
                FileBrowser.shared.reload()
            } catch {
                isExporting = false
                errorText = L("Export ไม่สำเร็จ: \(error.localizedDescription)", "Export failed: \(error.localizedDescription)")
            }
        }
    }
}

/// Thumbnail + editable note for one step.
private struct StepNoteRow: View {
    let folder: URL
    @Binding var entry: StepLog.Entry
    var isScreenshot = false
    let placeholder: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let first = entry.files.first {
                ThumbnailView(url: folder.appending(path: first))
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .frame(width: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(isScreenshot ? L("ภาพที่ \(entry.number): \(entry.files.first ?? "")", "Image \(entry.number): \(entry.files.first ?? "")")
                                  : L("ขั้นตอนที่ \(entry.number)", "Step \(entry.number)"))
                    .lineLimit(1)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Brand.primary)
                TextField(placeholder, text: $entry.note, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
            }
        }
        .padding(.vertical, 2)
    }
}
