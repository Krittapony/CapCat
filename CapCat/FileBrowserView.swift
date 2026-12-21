import SwiftUI
import UniformTypeIdentifiers
import Carbon.HIToolbox

/// The folder side of the dashboard: a Finder-like browser for the save folder.
struct FileBrowserView: View {
    @Bindable private var browser = FileBrowser.shared
    @State private var isDropTargeted = false
    @State private var isNamingFolder = false
    @State private var newFolderName = ""
    @State private var renameText = ""
    @FocusState private var searchFocused: Bool
    @State private var hostWindow: NSWindow?
    @State private var keyMonitor: Any?

    private let folderColumns = [GridItem(.adaptive(minimum: 210, maximum: 300), spacing: 14)]
    private let fileColumns = [GridItem(.adaptive(minimum: 180, maximum: 260), spacing: 16)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .padding(.bottom, 12)

            Divider().opacity(0.4)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if browser.visibleFolders.isEmpty && browser.visibleFiles.isEmpty {
                        emptyState
                    }
                    if !browser.visibleFolders.isEmpty {
                        section(L("โฟลเดอร์", "Folders"), count: browser.visibleFolders.count) {
                            LazyVGrid(columns: folderColumns, spacing: 14) {
                                ForEach(browser.visibleFolders) { FolderCard(entry: $0) }
                            }
                        }
                    }
                    if !browser.visibleFiles.isEmpty {
                        section(L("ไฟล์", "Files"), count: browser.visibleFiles.count) {
                            LazyVGrid(columns: fileColumns, spacing: 18) {
                                ForEach(browser.visibleFiles) { FileCard(entry: $0) }
                            }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Dragging a selected card carries every selected item — into CapCat folders
                // and out to Finder, OneDrive, Slack, etc.
                .dragContainer(for: URL.self, itemID: \.self) { urls in urls }
                .dragContainerSelection(browser.selectedURLs)
                .dragPreviewsFormation(.stack)
                .animation(.snappy, value: browser.visibleFiles.map(\.id))
                .animation(.snappy, value: browser.visibleFolders.map(\.id))
            }
            .contentShape(Rectangle())
            .onTapGesture { browser.selection.removeAll() }
            // Drop files from Finder (copied in) or cards from the library (moved).
            .dropDestination(for: URL.self) { urls, _ in
                browser.drop(urls, into: browser.currentFolder)
                return true
            } isTargeted: { isDropTargeted = $0 }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Brand.secondary, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                        .background(Brand.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }

            bottomBar
        }
        .background { keyboardShortcuts }
        .background(WindowReader { window in if hostWindow !== window { hostWindow = window } })
        .onAppear(perform: installKeyMonitor)
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
        // Don't let the search field grab focus when the window opens.
        .onChange(of: hostWindow) { _, window in
            DispatchQueue.main.async { window?.makeFirstResponder(nil) }
        }
        .onChange(of: browser.selection) { _, selection in
            if !selection.isEmpty { searchFocused = false }
        }
        .alert(L("โฟลเดอร์ใหม่", "New Folder"), isPresented: $isNamingFolder) {
            TextField(L("ชื่อโฟลเดอร์ เช่น BUG-123", "Folder name, e.g. BUG-123"), text: $newFolderName)
            Button(L("สร้าง", "Create")) { browser.createFolder(named: newFolderName) }
            Button(L("ยกเลิก", "Cancel"), role: .cancel) {}
        }
        .alert(L("เปลี่ยนชื่อ", "Rename"), isPresented: Binding(
            get: { browser.renameRequest != nil },
            set: { if !$0 { browser.renameRequest = nil } }
        )) {
            TextField(L("ชื่อใหม่", "New name"), text: $renameText)
            Button(L("เปลี่ยนชื่อ", "Rename")) {
                if let url = browser.renameRequest { browser.rename(url, to: renameText) }
            }
            Button(L("ยกเลิก", "Cancel"), role: .cancel) {}
        }
        .onChange(of: browser.renameRequest) { _, url in
            guard let url else { return }
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            renameText = isFolder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        }
        .sheet(isPresented: Binding(
            get: { browser.batchRenameRequest != nil },
            set: { if !$0 { browser.batchRenameRequest = nil } }
        )) {
            if let urls = browser.batchRenameRequest {
                BatchRenameSheet(urls: urls)
            }
        }
    }

    // MARK: - Header

    /// Two rows: where you are (◀ ▶ + folder name + path) and what you can do (filter, sort, actions).
    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 4) {
                    NavButton(symbol: "chevron.left", help: L("ย้อนกลับ (⌘[)", "Back (⌘[)"), enabled: browser.canGoBack) {
                        browser.goBack()
                    }
                    NavButton(symbol: "chevron.right", help: L("ไปข้างหน้า (⌘])", "Forward (⌘])"), enabled: browser.canGoForward) {
                        browser.goForward()
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Image(systemName: browser.isAtRoot ? "tray.full.fill" : "folder.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Brand.gradient)
                        Text(browser.isAtRoot ? L("คลังไฟล์", "Library") : browser.currentFolder.lastPathComponent)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if !browser.isAtRoot {
                        pathBar
                    }
                }

                Spacer(minLength: 12)

                searchField
            }

            HStack(spacing: 10) {
                ChipPicker(selection: $browser.filter, options: FileFilter.allCases.map { ($0, $0.title) })

                Menu {
                    Picker(L("เรียงตาม", "Sort by"), selection: $browser.sort) {
                        ForEach(FileSort.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(browser.sort.title, systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 12, weight: .medium))
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .fixedSize()
                .help(L("เรียงตาม", "Sort by"))

                Spacer()

                Button(action: importFromFinder) {
                    Label(L("นำเข้า", "Import"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .help(L("นำเข้าไฟล์ภาพ/วิดีโอ หรือลากจาก Finder มาวาง", "Import images/videos, or drop them from Finder"))

                Button {
                    newFolderName = ""
                    isNamingFolder = true
                } label: {
                    Label(L("โฟลเดอร์ใหม่", "New Folder"), systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.primary)
                .help("⇧⌘N")
            }
            .controlSize(.regular)
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(L("ค้นหาในโฟลเดอร์นี้", "Search this folder"), text: $browser.searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
            if !browser.searchText.isEmpty {
                Button { browser.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: 240)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .overlay(Capsule().strokeBorder(searchFocused ? Brand.primary.opacity(0.6) : .clear, lineWidth: 1.5))
    }

    /// Library › Sprint 4 › BUG-123 — every level is clickable and accepts drops.
    private var pathBar: some View {
        let trail = browser.breadcrumb
        return HStack(spacing: 4) {
            ForEach(Array(trail.enumerated()), id: \.element) { index, url in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                let title = index == 0 ? L("คลังไฟล์", "Library") : url.lastPathComponent
                let isCurrent = index == trail.count - 1
                Button(title) { browser.open(url) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.primary))
                    .lineLimit(1)
                    .disabled(isCurrent)
                    .dropDestination(for: URL.self) { urls, _ in
                        browser.drop(urls, into: url)
                        return true
                    }
            }
        }
    }

    private func section(_ title: String, count: Int, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: title, trailing: "\(count)")
            content()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: browser.searchText.isEmpty ? "tray" : "magnifyingglass")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Brand.gradient)
            Text(browser.searchText.isEmpty ? L("โฟลเดอร์นี้ยังว่าง", "This folder is empty")
                                            : L("ไม่พบไฟล์ที่ค้นหา", "No matching files"))
                .font(.headline)
            if browser.searchText.isEmpty {
                Text(L("ลากไฟล์จาก Finder มาวางที่นี่ได้", "Drop files from Finder here"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
        }
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        let selected = browser.selectedURLs
        return HStack(spacing: 10) {
            if selected.isEmpty {
                Text(L("\(browser.folders.count) โฟลเดอร์ • \(browser.files.count) ไฟล์",
                       "\(browser.folders.count) folders • \(browser.files.count) files"))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(L("คลิกเพื่อเลือก • ⌘/⇧ เลือกหลายไฟล์ • ดับเบิลคลิกเพื่อเปิด",
                       "Click to select • ⌘/⇧ for multiple • Double-click to open"))
                    .foregroundStyle(.tertiary)
            } else {
                Text(L("เลือก \(selected.count) รายการ", "\(selected.count) selected"))
                    .fontWeight(.semibold)
                Button(L("ยกเลิกเลือก", "Deselect")) { browser.selection.removeAll() }
                    .buttonStyle(.link)
                Spacer()
                Button { browser.requestRename(selected) } label: {
                    Label(selected.count > 1 ? L("เปลี่ยนชื่อหลายไฟล์", "Batch Rename") : L("เปลี่ยนชื่อ", "Rename"),
                          systemImage: "pencil")
                }
                Button { browser.newFolder(with: selected) } label: {
                    Label(L("โฟลเดอร์ใหม่จากที่เลือก", "New Folder with Selection"), systemImage: "folder.badge.plus")
                }
                .help("⌃⌘N")
                MoveMenu(urls: selected)
                Button { AppModel.shared.copyFiles(selected) } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                Button { browser.reveal(selected) } label: {
                    Image(systemName: "magnifyingglass")
                }
                .help(L("แสดงใน Finder", "Show in Finder"))
                Button(role: .destructive) { browser.trash(selected) } label: {
                    Image(systemName: "trash")
                }
                .help(L("ย้ายไปถังขยะ (⌘⌫)", "Move to Trash (⌘⌫)"))
            }
        }
        .font(.system(size: 12))
        .buttonStyle(.borderless)
        .padding(.horizontal, 20)
        .frame(height: 40)
        .background(.bar.opacity(0.6))
        .animation(.snappy(duration: 0.15), value: selected.isEmpty)
    }

    // MARK: - Keyboard

    /// ⌘A, ⌘⌫, ↩ and Esc are handled at the window level so they work even while
    /// the search field has focus (where SwiftUI shortcuts would go to the text field).
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = hostWindow, event.window === window, window.attachedSheet == nil else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let isTyping = searchFocused && !browser.searchText.isEmpty

            switch (Int(event.keyCode), flags) {
            case (kVK_ANSI_A, .command):
                // In a non-empty search field ⌘A still selects the text.
                if isTyping { return event }
                searchFocused = false
                window.makeFirstResponder(nil)
                browser.selectAll()
                return nil
            case (kVK_Delete, .command), (kVK_ForwardDelete, .command):
                guard !isTyping, !browser.selection.isEmpty else { return event }
                browser.trash(browser.selectedURLs)
                return nil
            case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []):
                // Only a single item; batch rename is opened explicitly from the menu / bottom bar.
                guard !searchFocused, browser.selection.count == 1 else { return event }
                browser.requestRename(browser.selectedURLs)
                return nil
            case (kVK_ANSI_LeftBracket, .command):
                guard !isTyping else { return event }
                browser.goBack()
                return nil
            case (kVK_ANSI_RightBracket, .command):
                guard !isTyping else { return event }
                browser.goForward()
                return nil
            case (kVK_ANSI_Z, .command):
                guard !isTyping else { return event }
                browser.undo()
                return nil
            case (kVK_Escape, []):
                if searchFocused {
                    searchFocused = false
                    window.makeFirstResponder(nil)
                    return nil
                }
                guard !browser.selection.isEmpty else { return event }
                browser.selection.removeAll()
                return nil
            default:
                return event
            }
        }
    }

    private var keyboardShortcuts: some View {
        let active = !searchFocused
        return ZStack {
            Button("") { browser.goUp() }
                .keyboardShortcut(KeyboardShortcut(.upArrow, modifiers: .command))
            Button("") {
                newFolderName = ""
                isNamingFolder = true
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("") { browser.newFolder(with: browser.selectedURLs) }
                .keyboardShortcut(active && !browser.selection.isEmpty ? KeyboardShortcut("n", modifiers: [.command, .control]) : nil)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private func importFromFinder() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .movie, .mpeg4Movie, .quickTimeMovie]
        panel.prompt = L("นำเข้า", "Import")
        guard panel.runModal() == .OK else { return }
        browser.importFiles(panel.urls, into: browser.currentFolder)
    }
}

// MARK: - Cards

private struct FolderCard: View {
    let entry: FileEntry

    @State private var isHovering = false
    @State private var isTargeted = false
    private var browser: FileBrowser { .shared }
    private var isSelected: Bool { browser.selection.contains(entry.url) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isTargeted ? "folder.fill.badge.plus" : "folder.fill")
                .font(.system(size: 26))
                .foregroundStyle(Brand.gradient)
                .symbolEffect(.bounce, value: isTargeted)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(entry.itemCount == 0 ? L("ว่าง", "Empty") : L("\(entry.itemCount) รายการ", "\(entry.itemCount) items"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxHeight: .infinity)
        .help(entry.name)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected || isTargeted ? Brand.secondary.opacity(0.16) : Color.primary.opacity(isHovering ? 0.07 : 0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected || isTargeted ? Brand.secondary : Color.primary.opacity(0.07),
                              lineWidth: isSelected || isTargeted ? 1.5 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture(count: 2) { browser.open(entry.url) }
        .simultaneousGesture(TapGesture().onEnded { browser.click(entry.url) })
        .onHover { hovering in withAnimation(.snappy(duration: 0.12)) { isHovering = hovering } }
        .draggable(containerItemID: entry.url)
        .dropDestination(for: URL.self) { urls, _ in
            browser.drop(urls, into: entry.url)
            return true
        } isTargeted: { targeted in
            withAnimation(.snappy(duration: 0.12)) { isTargeted = targeted }
        }
        .contextMenu { FileContextMenu(entry: entry) }
    }
}

private struct FileCard: View {
    let entry: FileEntry

    @State private var isHovering = false
    private var browser: FileBrowser { .shared }
    private var isSelected: Bool { browser.selection.contains(entry.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ThumbnailView(url: entry.url)
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(isSelected ? Brand.secondary : Color.primary.opacity(isHovering ? 0.18 : 0.08),
                                      lineWidth: isSelected ? 3 : 1)
                }
                .overlay(alignment: .topLeading) {
                    if entry.isVideo {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(.black.opacity(0.55), in: Circle())
                            .padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.white, Brand.secondary)
                            .padding(7)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .shadow(color: .black.opacity(isHovering ? 0.22 : 0.1), radius: isHovering ? 12 : 5, y: isHovering ? 6 : 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Brand.secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(entry.date.formatted(.relative(presentation: .named)) + "  •  "
                     + ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .scaleEffect(isHovering ? 1.012 : 1)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { AppModel.shared.openFile(entry.url) }
        .simultaneousGesture(TapGesture().onEnded { browser.click(entry.url) })
        .onHover { hovering in withAnimation(.snappy(duration: 0.15)) { isHovering = hovering } }
        .animation(.snappy(duration: 0.15), value: isSelected)
        // Drag onto a folder to move (the whole selection comes along), or out to Jira / Slack / Finder.
        .draggable(containerItemID: entry.url)
        .contextMenu { FileContextMenu(entry: entry) }
    }
}

/// Right-click menu; acts on the whole selection when the clicked item is part of it.
private struct FileContextMenu: View {
    let entry: FileEntry
    private var browser: FileBrowser { .shared }

    var body: some View {
        let targets = browser.dragGroup(for: entry.url)
        Button(L("เปิด", "Open"), systemImage: entry.isFolder ? "folder" : "arrow.up.forward.app") {
            if entry.isFolder { browser.open(entry.url) } else { AppModel.shared.openFile(entry.url) }
        }
        if !entry.isFolder {
            Button("Copy", systemImage: "doc.on.doc") { AppModel.shared.copyFiles(targets.filter { !$0.hasDirectoryPath }) }
        }
        Button(targets.count > 1 ? L("เปลี่ยนชื่อ \(targets.count) รายการ…", "Rename \(targets.count) Items…")
                                 : L("เปลี่ยนชื่อ…", "Rename…"), systemImage: "pencil") {
            browser.requestRename(targets)
        }
        Button(L("โฟลเดอร์ใหม่จาก \(targets.count) รายการที่เลือก", "New Folder with Selection (\(targets.count) Items)"),
               systemImage: "folder.badge.plus") {
            browser.newFolder(with: targets)
        }
        MoveMenu(urls: targets)
        Button(L("แสดงใน Finder", "Show in Finder"), systemImage: "magnifyingglass") { browser.reveal(targets) }
        Divider()
        Button(L("ย้ายไปถังขยะ", "Move to Trash"), systemImage: "trash", role: .destructive) { browser.trash(targets) }
    }
}

/// "Move to" submenu listing every folder in the library, plus any other location.
private struct MoveMenu: View {
    let urls: [URL]
    private var browser: FileBrowser { .shared }

    var body: some View {
        Menu {
            ForEach(browser.allFolders, id: \.url) { folder in
                Button {
                    browser.move(urls, to: folder.url)
                } label: {
                    Text(String(repeating: "    ", count: folder.depth)
                         + (folder.depth == 0 ? L("คลังไฟล์ (หลัก)", "Library (root)") : folder.url.lastPathComponent))
                }
                .disabled(folder.url == browser.currentFolder || urls.contains(folder.url))
            }
            Divider()
            Button(L("เลือกตำแหน่งอื่น…", "Choose Another Location…")) { browser.moveToChosenLocation(urls) }
        } label: {
            Label(L("ย้ายไปที่", "Move to"), systemImage: "folder.badge.gearshape")
        }
    }
}

// MARK: - Batch rename

private struct BatchRenameSheet: View {
    let urls: [URL]

    @Environment(\.dismiss) private var dismiss
    @State private var rule = BatchRenameRule()
    private var browser: FileBrowser { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("เปลี่ยนชื่อ \(urls.count) ไฟล์", "Rename \(urls.count) Files"))
                .font(.title3.bold())

            Picker(L("รูปแบบ", "Mode"), selection: $rule.mode) {
                ForEach(BatchRenameRule.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Form {
                switch rule.mode {
                case .sequence:
                    TextField(L("ชื่อ", "Name"), text: $rule.baseName)
                    Stepper(L("เริ่มที่ \(rule.startNumber)", "Start at \(rule.startNumber)"), value: $rule.startNumber, in: 0...9999)
                    Picker(L("จำนวนหลัก", "Digits"), selection: $rule.digits) {
                        Text("1").tag(1)
                        Text("01").tag(2)
                        Text("001").tag(3)
                    }
                case .replace:
                    TextField(L("ค้นหา", "Find"), text: $rule.find)
                    TextField(L("แทนที่ด้วย", "Replace with"), text: $rule.replace)
                case .affix:
                    TextField(L("เติมหน้า", "Prefix"), text: $rule.prefix)
                    TextField(L("ต่อท้าย", "Suffix"), text: $rule.suffix)
                }
            }
            .formStyle(.grouped)
            .frame(height: 150)

            VStack(alignment: .leading, spacing: 6) {
                Text(L("ตัวอย่าง", "Preview"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(Array(browser.batchPreview(Array(urls.prefix(5)), rule: rule).enumerated()), id: \.offset) { _, pair in
                    HStack(spacing: 6) {
                        Text(pair.old).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
                        Text(pair.new).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    }
                    .font(.system(size: 12))
                }
                if urls.count > 5 {
                    Text(L("และอีก \(urls.count - 5) ไฟล์", "and \(urls.count - 5) more"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            HStack {
                Spacer()
                Button(L("ยกเลิก", "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("เปลี่ยนชื่อ", "Rename")) {
                    browser.batchRename(urls, rule: rule)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
            }
        }
        .padding(22)
        .frame(width: 460)
    }
}

/// ◀ ▶ navigation button: a plain, always-clickable control with clear disabled state.
private struct NavButton: View {
    let symbol: String
    let help: String
    let enabled: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(enabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(enabled && isHovering ? 0.12 : 0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .disabled(!enabled)
        .help(help)
        .onHover { isHovering = $0 }
    }
}
