import SwiftUI
import UniformTypeIdentifiers

/// A file or folder shown in the dashboard browser.
struct FileEntry: Identifiable, Hashable {
    let url: URL
    let isFolder: Bool
    let date: Date
    let size: Int64
    /// What's directly inside (folders only).
    var contents = FolderContents()

    var id: URL { url }
    /// Uses the known folder flag (no disk access — this runs on every render and sort).
    var name: String {
        if isFolder || url.pathExtension.isEmpty { return url.lastPathComponent }
        return url.deletingPathExtension().lastPathComponent
    }
    var isVideo: Bool { CaptureItem.videoExtensions.contains(url.pathExtension.lowercased()) }
}

/// What a folder directly holds.
struct FolderContents: Hashable {
    var images = 0
    var videos = 0
    var folders = 0
    /// A capture to show as the folder's picture.
    var cover: URL?

    /// "8 images, 1 video"
    var text: String {
        func part(_ count: Int, _ thai: String, _ english: String) -> String? {
            count == 0 ? nil : L("\(count) \(thai)", "\(count) \(english)\(count == 1 ? "" : "s")")
        }
        let parts = [part(folders, "โฟลเดอร์", "folder"), part(images, "ภาพ", "image"), part(videos, "วิดีโอ", "video")].compactMap { $0 }
        return parts.isEmpty ? L("ว่าง", "Empty") : parts.joined(separator: ", ")
    }
}

/// How the browser shows folders.
enum FolderViewMode: String, CaseIterable, Identifiable {
    case grid, list, tree

    var id: String { rawValue }
    var title: String {
        switch self {
        case .grid: L("การ์ด", "Grid")
        case .list: L("รายการ", "List")
        case .tree: L("โครงสร้างโฟลเดอร์", "Folder tree")
        }
    }
    var symbol: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .list: "list.bullet"
        case .tree: "sidebar.left"
        }
    }
}

/// One visible row of the folder tree.
struct FolderTreeRow: Identifiable {
    let entry: FileEntry
    let depth: Int
    let isExpanded: Bool

    var id: URL { entry.url }
}

enum FileFilter: String, CaseIterable, Identifiable {
    case all, images, videos

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: L("ทั้งหมด", "All")
        case .images: L("ภาพ", "Images")
        case .videos: L("วิดีโอ", "Videos")
        }
    }
}

enum FileSort: String, CaseIterable, Identifiable {
    case newest, oldest, name, size

    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: L("ใหม่สุดก่อน", "Newest first")
        case .oldest: L("เก่าสุดก่อน", "Oldest first")
        case .name: L("ชื่อ A ถึง Z", "Name A to Z")
        case .size: L("ขนาดใหญ่สุดก่อน", "Largest first")
        }
    }
}

/// How several files are renamed at once (Finder-style).
struct BatchRenameRule {
    enum Mode: String, CaseIterable, Identifiable {
        case sequence, replace, affix

        var id: String { rawValue }
        var title: String {
            switch self {
            case .sequence: L("ตั้งชื่อใหม่ + ลำดับ", "Name + number")
            case .replace: L("ค้นหาและแทนที่", "Find & replace")
            case .affix: L("เติมหน้า / ต่อท้าย", "Add prefix / suffix")
            }
        }
    }

    var mode: Mode = .sequence
    var baseName = "BUG"
    var startNumber = 1
    var digits = 2
    var find = ""
    var replace = ""
    var prefix = ""
    var suffix = ""

    /// New base name (without extension) for the file at `index` in the batch.
    func newName(for original: String, index: Int) -> String {
        let name: String
        switch mode {
        case .sequence:
            let number = String(format: "%0\(max(1, digits))d", startNumber + index)
            name = baseName.isEmpty ? number : "\(baseName) \(number)"
        case .replace:
            name = find.isEmpty ? original : original.replacingOccurrences(of: find, with: replace)
        case .affix:
            name = prefix + original + suffix
        }
        return FileNaming.sanitized(name)
    }
}

/// Splits a URL into (name, extension) without mangling names that contain dots.
/// Folders keep their full name ("1. Login error" stays "1. Login error"), and files only
/// lose a real extension ("Step 1.png" → "Step 1" + "png"). URL's own deletingPathExtension
/// turns "1. Login error" into "1", which renamed folders when they were moved.
func splitFileName(_ url: URL) -> (base: String, ext: String) {
    let isFolder = url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    let ext = url.pathExtension
    guard !isFolder, !ext.isEmpty else { return (url.lastPathComponent, "") }
    return (url.deletingPathExtension().lastPathComponent, ext)
}

/// State and file operations for the dashboard's folder browser.
@Observable
final class FileBrowser {
    static let shared = FileBrowser()

    private(set) var currentFolder: URL
    private(set) var folders: [FileEntry] = []
    private(set) var files: [FileEntry] = []
    var selection: Set<URL> = []
    var searchText = ""
    var filter: FileFilter {
        didSet { AppSettings.shared.browserFilter = filter.rawValue }
    }
    var sort: FileSort {
        didSet { AppSettings.shared.browserSort = sort.rawValue }
    }
    var viewMode: FolderViewMode {
        didSet {
            AppSettings.shared.browserViewMode = viewMode.rawValue
            // The tree hides the folder section, so nothing invisible may stay selected.
            selection.removeAll()
            expandToCurrent()
            reload()
        }
    }
    /// Rows of the folder tree (tree view only).
    private(set) var treeRows: [FolderTreeRow] = []
    private var expanded: Set<[String]> = []
    /// Total size of each listed folder, filled in the background (list view only).
    private(set) var folderSizes: [URL: Int64] = [:]
    @ObservationIgnored private var sizeTask: Task<Void, Never>?

    /// UI requests raised from cards / menus, presented by the browser view.
    var renameRequest: URL?
    var batchRenameRequest: [URL]?

    /// Anchor for shift-click range selection.
    @ObservationIgnored private var selectionAnchor: URL?
    private var settings: AppSettings { .shared }

    private init() {
        let settings = AppSettings.shared
        filter = FileFilter(rawValue: settings.browserFilter) ?? .all
        sort = FileSort(rawValue: settings.browserSort) ?? .newest
        viewMode = FolderViewMode(rawValue: settings.browserViewMode) ?? .grid
        // Restore the folder the user had open last time, if it still exists.
        let root = settings.saveFolderURL.standardizedFileURL
        let remembered = settings.browserFolder.isEmpty ? root : root.appending(path: settings.browserFolder, directoryHint: .isDirectory)
        currentFolder = FileManager.default.fileExists(atPath: remembered.path(percentEncoded: false)) ? remembered.standardizedFileURL : root
        expandToCurrent()
        reload()
    }

    // MARK: - Navigation

    var rootFolder: URL { settings.saveFolderURL.standardizedFileURL }
    /// The save folder's own name, shown wherever the root appears.
    var rootName: String { rootFolder.lastPathComponent }
    var isAtRoot: Bool { currentFolder.isSameLocation(as: rootFolder) }

    /// Folders from the root down to the current one, for the breadcrumb.
    var breadcrumb: [URL] {
        var trail: [URL] = []
        var url = currentFolder
        while url.isInside(rootFolder) {
            trail.insert(url, at: 0)
            if url == rootFolder { break }
            url = url.deletingLastPathComponent().standardizedFileURL
        }
        return trail.isEmpty ? [rootFolder] : trail
    }

    /// Finder-style history for the ◀ ▶ buttons.
    private(set) var backStack: [URL] = []
    private(set) var forwardStack: [URL] = []
    var canGoBack: Bool { !backStack.isEmpty || !isAtRoot }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func open(_ folder: URL) {
        let target = folder.standardizedFileURL
        guard !target.isSameLocation(as: currentFolder) else { reload(); return }
        backStack.append(currentFolder)
        forwardStack.removeAll()
        show(target)
    }

    /// ◀: the previously viewed folder; with no history, the parent folder.
    func goBack() {
        if let previous = backStack.popLast() {
            forwardStack.append(currentFolder)
            show(previous)
        } else if !isAtRoot {
            forwardStack.append(currentFolder)
            show(currentFolder.deletingLastPathComponent())
        }
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(currentFolder)
        show(next)
    }

    func goUp() {
        guard !isAtRoot else { return }
        open(currentFolder.deletingLastPathComponent())
    }

    private func show(_ folder: URL) {
        currentFolder = folder.standardizedFileURL
        selection.removeAll()
        searchText = ""
        rememberFolder()
        expandToCurrent()
        reload()
    }

    /// Back to the root, e.g. after the save folder changes in Settings.
    func resetToRoot() {
        backStack.removeAll()
        forwardStack.removeAll()
        show(rootFolder)
    }

    private func rememberFolder() {
        let root = rootFolder.standardizedFileURL.pathComponents
        let current = currentFolder.standardizedFileURL.pathComponents
        settings.browserFolder = currentFolder.isInside(rootFolder)
            ? current.dropFirst(root.count).joined(separator: "/")
            : ""
    }

    // MARK: - Listing

    func reload() {
        if !FileManager.default.fileExists(atPath: currentFolder.path(percentEncoded: false)) {
            currentFolder = rootFolder
            try? FileManager.default.createDirectory(at: rootFolder, withIntermediateDirectories: true)
        }
        let keys: [URLResourceKey] = [.isDirectoryKey, .creationDateKey, .fileSizeKey, .isPackageKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: currentFolder, includingPropertiesForKeys: keys,
                                                                  options: [.skipsHiddenFiles])) ?? []
        let allowed = CaptureItem.imageExtensions.union(CaptureItem.videoExtensions)
        var newFolders: [FileEntry] = []
        var newFiles: [FileEntry] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let date = values?.creationDate ?? .distantPast
            if values?.isDirectory == true, values?.isPackage != true {
                newFolders.append(FileEntry(url: url.standardizedFileURL, isFolder: true, date: date, size: 0,
                                            contents: Self.contents(of: url)))
            } else if allowed.contains(url.pathExtension.lowercased()) {
                newFiles.append(FileEntry(url: url.standardizedFileURL, isFolder: false, date: date,
                                          size: Int64(values?.fileSize ?? 0)))
            }
        }
        folders = newFolders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        files = newFiles
        // Drop selections that no longer exist.
        let existing = Set(newFolders.map(\.url) + newFiles.map(\.url))
        selection = selection.intersection(existing)
        treeRows = viewMode == .tree ? makeTreeRows() : []
        loadFolderSizes()
    }

    private static func contents(of folder: URL) -> FolderContents {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        var result = FolderContents()
        for url in urls {
            let values = try? url.resourceValues(forKeys: keys)
            let ext = url.pathExtension.lowercased()
            if values?.isDirectory == true {
                if values?.isPackage != true { result.folders += 1 }
                continue
            } else if CaptureItem.imageExtensions.contains(ext) {
                result.images += 1
            } else if CaptureItem.videoExtensions.contains(ext) {
                result.videos += 1
            } else {
                continue
            }
            // File names start with a date or step number, so the last name is normally the newest.
            if url.lastPathComponent > (result.cover?.lastPathComponent ?? "") { result.cover = url }
        }
        return result
    }

    /// Adds up folder sizes off the main thread; big libraries would freeze the window otherwise.
    private func loadFolderSizes() {
        sizeTask?.cancel()
        guard viewMode == .list else { return }
        let urls = folders.map(\.url)
        sizeTask = Task {
            for url in urls {
                let size = await Task.detached(priority: .utility) { Self.totalSize(of: url) }.value
                if Task.isCancelled { return }
                folderSizes[url] = size
            }
        }
    }

    nonisolated private static func totalSize(of folder: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])
        var total: Int64 = 0
        while let url = files?.nextObject() as? URL {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    // MARK: - Folder tree

    /// Only expanded folders are read, so the tree stays quick however deep the save folder is.
    private func makeTreeRows() -> [FolderTreeRow] {
        var rows: [FolderTreeRow] = []
        func add(_ url: URL, depth: Int) {
            let contents = Self.contents(of: url)
            let isExpanded = depth == 0 || expanded.contains(url.normalizedComponents)
            rows.append(FolderTreeRow(entry: FileEntry(url: url, isFolder: true, date: .distantPast, size: 0, contents: contents),
                                      depth: depth, isExpanded: isExpanded))
            guard isExpanded, contents.folders > 0 else { return }
            for child in Self.subfolders(of: url) { add(child, depth: depth + 1) }
        }
        add(rootFolder, depth: 0)
        return rows
    }

    private static func subfolders(of folder: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        return urls.filter {
            let values = try? $0.resourceValues(forKeys: keys)
            return values?.isDirectory == true && values?.isPackage != true
        }
        .map(\.standardizedFileURL)
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func toggleExpanded(_ folder: URL) {
        let key = folder.normalizedComponents
        if expanded.remove(key) == nil { expanded.insert(key) }
        treeRows = makeTreeRows()
    }

    /// Opens the branch that leads to the current folder.
    private func expandToCurrent() {
        expanded.formUnion(breadcrumb.map(\.normalizedComponents))
    }

    /// Keeps the open folder open when it, or a folder above it, is renamed or moved.
    private func follow(from: URL, to: URL) {
        guard currentFolder.isInside(from), to.isInside(rootFolder) else { return }
        let rest = currentFolder.standardizedFileURL.pathComponents.dropFirst(from.standardizedFileURL.pathComponents.count)
        currentFolder = rest.reduce(to) { $0.appending(path: $1, directoryHint: .isDirectory) }.standardizedFileURL
        rememberFolder()
        expandToCurrent()
    }

    /// Folders shown in the main area. The tree already lists them, so there they only appear as search results.
    var visibleFolders: [FileEntry] {
        if viewMode == .tree && searchText.isEmpty { return [] }
        var result = searchText.isEmpty ? folders : folders.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        guard viewMode == .list else { return result }
        switch sort {
        case .newest: result.sort { $0.date > $1.date }
        case .oldest: result.sort { $0.date < $1.date }
        case .name: break
        case .size: result.sort { folderSizes[$0.url, default: 0] > folderSizes[$1.url, default: 0] }
        }
        return result
    }

    var visibleFiles: [FileEntry] {
        var result = files
        switch filter {
        case .all: break
        case .images: result = result.filter { !$0.isVideo }
        case .videos: result = result.filter(\.isVideo)
        }
        if !searchText.isEmpty {
            result = result.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
        switch sort {
        case .newest: result.sort { $0.date > $1.date }
        case .oldest: result.sort { $0.date < $1.date }
        case .name: result.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: result.sort { $0.size > $1.size }
        }
        return result
    }

    /// Everything in display order (folders first), used for shift-click ranges and ⌘A.
    private var orderedURLs: [URL] { visibleFolders.map(\.url) + visibleFiles.map(\.url) }

    // MARK: - Selection

    /// Finder-style: click selects, ⌘-click toggles, ⇧-click selects a range.
    func click(_ url: URL) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selection.contains(url) { selection.remove(url) } else { selection.insert(url) }
            selectionAnchor = url
        } else if flags.contains(.shift), let anchor = selectionAnchor,
                  let from = orderedURLs.firstIndex(of: anchor), let to = orderedURLs.firstIndex(of: url) {
            selection = Set(orderedURLs[min(from, to)...max(from, to)])
        } else {
            selection = [url]
            selectionAnchor = url
        }
    }

    func selectAll() {
        selection = Set(orderedURLs)
    }

    var selectedURLs: [URL] { orderedURLs.filter(selection.contains) }

    /// Dragging one selected item drags the whole selection.
    func dragGroup(for url: URL) -> [URL] {
        selection.contains(url) ? selectedURLs : [url]
    }

    // MARK: - Operations

    /// One item opens a simple rename; several open the batch rename sheet.
    func requestRename(_ urls: [URL]) {
        if urls.count == 1 {
            renameRequest = urls.first
        } else if urls.count > 1 {
            batchRenameRequest = urls
        }
    }

    func createFolder(named rawName: String) {
        let name = FileNaming.sanitized(rawName)
        let url = currentFolder.appending(path: name, directoryHint: .isDirectory)
        perform {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            selection = [url.standardizedFileURL]
        }
    }

    /// Finder's "New Folder with Selection": makes a folder, moves the items in, then asks for a name.
    func newFolder(with urls: [URL]) {
        guard !urls.isEmpty else { return }
        let folder = uniqueURL(in: currentFolder, base: L("โฟลเดอร์ใหม่", "New Folder"), ext: "").standardizedFileURL
        var created = false
        perform {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            created = true
            var changes: [FileChange] = []
            defer { recordUndo(changes, createdFolder: folder) }
            for url in urls.map(\.standardizedFileURL) where url != folder {
                let destination = uniqueURL(in: folder, base: splitFileName(url).base, ext: splitFileName(url).ext)
                try FileManager.default.moveItem(at: url, to: destination)
                changes.append(FileChange(from: url, to: destination))
            }
            selection = [folder]
        }
        if created { renameRequest = folder }
    }

    /// Renames one file (keeping its extension) or folder.
    func rename(_ url: URL, to rawName: String) {
        let (_, ext) = splitFileName(url)
        var name = FileNaming.sanitized(rawName)
        // Typing the extension too ("login.png") shouldn't give "login.png.png".
        if !ext.isEmpty, name.lowercased().hasSuffix("." + ext.lowercased()) {
            name = String(name.dropLast(ext.count + 1))
        }
        let fileName = ext.isEmpty ? name : "\(name).\(ext)"
        let destination = url.deletingLastPathComponent().appending(path: fileName)
        guard destination.lastPathComponent != url.lastPathComponent else { return }
        // Only letter case changed: the disk sees the same file, so don't report a clash.
        let caseOnly = destination.lastPathComponent.lowercased() == url.lastPathComponent.lowercased()
        perform {
            guard caseOnly || !FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) else {
                throw FileBrowserError.nameTaken(fileName)
            }
            try FileManager.default.moveItem(at: url, to: destination)
            recordUndo([FileChange(from: url, to: destination)])
            follow(from: url, to: destination)
            selection = [destination.standardizedFileURL]
        }
    }

    /// Previews what each file would be renamed to.
    func batchPreview(_ urls: [URL], rule: BatchRenameRule) -> [(old: String, new: String)] {
        urls.enumerated().map { index, url in
            let (base, rawExt) = splitFileName(url)
            let ext = rawExt.isEmpty ? "" : ".\(rawExt)"
            return (base + ext, rule.newName(for: base, index: index) + ext)
        }
    }

    func batchRename(_ urls: [URL], rule: BatchRenameRule) {
        perform {
            var renamed: Set<URL> = []
            var changes: [FileChange] = []
            defer { recordUndo(changes) }
            for (index, url) in urls.enumerated() {
                let (base, ext) = splitFileName(url)
                let newBase = rule.newName(for: base, index: index)
                guard newBase != base else { renamed.insert(url); continue }
                let destination = uniqueURL(in: url.deletingLastPathComponent(), base: newBase, ext: ext)
                try FileManager.default.moveItem(at: url, to: destination)
                changes.append(FileChange(from: url, to: destination))
                renamed.insert(destination.standardizedFileURL)
            }
            selection = renamed
            Toast.show(L("เปลี่ยนชื่อ \(urls.count) ไฟล์แล้ว", "Renamed \(urls.count) files"), symbol: "pencil", tint: Brand.secondary)
        }
    }

    /// Handles a drop onto `folder`: files from inside the library are moved,
    /// files from elsewhere (e.g. Finder) are copied in.
    func drop(_ urls: [URL], into folder: URL) {
        let folder = folder.standardizedFileURL
        // Dragging one selected card carries the whole selection.
        let dragged = urls.map(\.standardizedFileURL)
        let isSelected = dragged.count == 1 && selection.contains { $0.isSameLocation(as: dragged[0]) }
        let expanded = isSelected ? selectedURLs : dragged
        let inside = expanded.filter { $0.isInside(rootFolder) }
        let external = expanded.filter { !$0.isInside(rootFolder) }
        if !inside.isEmpty { move(inside, to: folder) }
        if !external.isEmpty { importFiles(external, into: folder) }
    }

    func move(_ urls: [URL], to folder: URL) {
        let folder = folder.standardizedFileURL
        perform {
            var moved = 0
            var changes: [FileChange] = []
            defer { recordUndo(changes) }
            for url in urls.map(\.standardizedFileURL) {
                // Skip no-ops and moving a folder into itself or one of its sub-folders.
                guard !url.deletingLastPathComponent().isSameLocation(as: folder),
                      !folder.isInside(url) else { continue }
                let destination = uniqueURL(in: folder, base: splitFileName(url).base, ext: splitFileName(url).ext)
                try FileManager.default.moveItem(at: url, to: destination)
                changes.append(FileChange(from: url, to: destination))
                follow(from: url, to: destination)
                moved += 1
            }
            if moved > 0 {
                selection.removeAll()
                Toast.show(L("ย้าย \(moved) รายการไป \(folder.lastPathComponent) แล้ว", "Moved \(moved) item(s) to \(folder.lastPathComponent)"),
                           symbol: "folder.fill", tint: Brand.secondary)
            }
        }
    }

    /// "Move to…" anywhere on disk.
    func moveToChosenLocation(_ urls: [URL]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = currentFolder
        panel.prompt = L("ย้ายมาที่นี่", "Move Here")
        NSApp.activate()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        move(urls, to: folder)
    }

    func importFiles(_ urls: [URL], into folder: URL) {
        let allowed = CaptureItem.imageExtensions.union(CaptureItem.videoExtensions)
        perform {
            var copied = 0
            for url in urls where allowed.contains(url.pathExtension.lowercased()) {
                let destination = uniqueURL(in: folder, base: splitFileName(url).base, ext: splitFileName(url).ext)
                try FileManager.default.copyItem(at: url, to: destination)
                copied += 1
            }
            let skipped = urls.count - copied
            if copied > 0 && skipped == 0 {
                Toast.show(L("นำเข้า \(copied) ไฟล์แล้ว", "Imported \(copied) file(s)"), symbol: "square.and.arrow.down.fill")
            } else if skipped > 0 {
                Toast.show(L("นำเข้า \(copied) ไฟล์  ข้าม \(skipped) รายการที่ไม่ใช่ภาพ/วิดีโอ",
                             "Imported \(copied), skipped \(skipped) item(s) that aren't images or videos"),
                           symbol: "square.and.arrow.down", tint: .orange)
            }
        }
    }

    /// Moves items to the Trash. Asks first when more than one item or any folder is involved,
    /// and records the Trash locations so ⌘Z can put everything back.
    func trash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let folderCount = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.count
        if urls.count > 1 || folderCount > 0 {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("ย้าย \(urls.count) รายการไปถังขยะ?", "Move \(urls.count) item(s) to the Trash?")
            let names = urls.prefix(5).map { $0.lastPathComponent }.joined(separator: "\n")
                + (urls.count > 5 ? "\n" + L("และอีก \(urls.count - 5) รายการ", "and \(urls.count - 5) more") : "")
            alert.informativeText = names + (folderCount > 0
                ? "\n\n" + L("รวมไฟล์ทั้งหมดในโฟลเดอร์ \(folderCount) โฟลเดอร์", "Includes everything inside \(folderCount) folder(s).")
                : "")
            alert.addButton(withTitle: L("ย้ายไปถังขยะ", "Move to Trash"))
            alert.addButton(withTitle: L("ยกเลิก", "Cancel"))
            alert.buttons.first?.hasDestructiveAction = true
            // Return confirms only the safe choice.
            alert.buttons.first?.keyEquivalent = ""
            alert.buttons.last?.keyEquivalent = "\r"
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        perform {
            var changes: [FileChange] = []
            defer { recordUndo(changes) }
            for url in urls {
                var trashed: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
                if let trashed { changes.append(FileChange(from: url, to: trashed as URL)) }
            }
            selection.subtract(urls)
            Toast.show(L("ย้าย \(urls.count) รายการไปถังขยะแล้ว  กด ⌘Z เพื่อกู้คืน", "Moved \(urls.count) item(s) to the Trash. Press ⌘Z to restore"),
                       symbol: "trash.fill", tint: .orange)
        }
    }

    func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// All folders inside the library (depth-limited), for the "Move to" menu.
    var allFolders: [(url: URL, depth: Int)] {
        var result: [(URL, Int)] = [(rootFolder, 0)]
        func walk(_ folder: URL, depth: Int) {
            guard depth < 4 else { return }
            for child in Self.subfolders(of: folder) {
                result.append((child, depth + 1))
                walk(child, depth: depth + 1)
            }
        }
        walk(rootFolder, depth: 0)
        return result
    }

    // MARK: - Undo

    struct FileChange {
        let from: URL
        let to: URL
    }

    private struct UndoStep {
        let changes: [FileChange]
        let createdFolder: URL?
    }

    @ObservationIgnored private var undoStack: [UndoStep] = []
    var canUndo: Bool { !undoStack.isEmpty }

    private func recordUndo(_ changes: [FileChange], createdFolder: URL? = nil) {
        guard !changes.isEmpty || createdFolder != nil else { return }
        undoStack.append(UndoStep(changes: changes, createdFolder: createdFolder))
        if undoStack.count > 50 { undoStack.removeFirst() }
    }

    /// ⌘Z: puts the last move / rename back.
    func undo() {
        guard let step = undoStack.popLast() else {
            Toast.show(L("ไม่มีอะไรให้ย้อนกลับ", "Nothing to undo"), symbol: "arrow.uturn.backward", tint: .orange)
            return
        }
        perform {
            for change in step.changes.reversed() where FileManager.default.fileExists(atPath: change.to.path(percentEncoded: false)) {
                guard !FileManager.default.fileExists(atPath: change.from.path(percentEncoded: false)) else { continue }
                try FileManager.default.moveItem(at: change.to, to: change.from)
                follow(from: change.to, to: change.from)
            }
            if let created = step.createdFolder,
               (try? FileManager.default.contentsOfDirectory(atPath: created.path(percentEncoded: false)))?.filter({ $0 != ".DS_Store" }).isEmpty == true {
                try? FileManager.default.removeItem(at: created)
            }
            selection = Set(step.changes.map(\.from.standardizedFileURL))
            Toast.show(L("ย้อนกลับแล้ว", "Undone"), symbol: "arrow.uturn.backward.circle.fill", tint: Brand.primary)
        }
    }

    // MARK: - Helpers

    private func uniqueURL(in folder: URL, base: String, ext: String) -> URL {
        func make(_ name: String) -> URL {
            ext.isEmpty ? folder.appending(path: name, directoryHint: .isDirectory) : folder.appending(path: "\(name).\(ext)")
        }
        var url = make(base)
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = make("\(base) (\(counter))")
            counter += 1
        }
        return url
    }

    /// Runs a file operation, reports errors, then refreshes the listing and the menu bar recents.
    private func perform(_ operation: () throws -> Void) {
        do {
            try operation()
        } catch {
            Toast.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", tint: .red)
        }
        reload()
        AppModel.shared.reloadRecents()
    }
}

enum FileBrowserError: LocalizedError {
    case nameTaken(String)

    var errorDescription: String? {
        switch self {
        case .nameTaken(let name): L("มีไฟล์ชื่อ \"\(name)\" อยู่แล้ว", "\"\(name)\" already exists")
        }
    }
}
