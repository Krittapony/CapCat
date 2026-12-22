import AppKit

/// Per-folder record of a Step Recorder session, saved as `steps.json` next to the screenshots.
/// It holds what the images can't: when each click happened, in which app/window, plus the
/// tester's own notes and report header, so a report can be exported (and re-exported) later.
struct StepLog: Codable {
    struct Entry: Codable, Identifiable {
        var number: Int
        /// Image file names in this folder, e.g. ["Step 03.png", "Step 03 (after).png"].
        var files: [String]
        var time: Date
        var app: String?
        var window: String?
        var note: String = ""

        var id: Int { number }
    }

    var title: String = ""
    var testCase: String = ""
    var tester: String = ""
    var environment: String = ""
    var result: StepResult = .none
    var summary: String = ""
    var steps: [Entry] = []

    static let fileName = "steps.json"

    // MARK: - Load / save

    /// Reads `steps.json`, then adds any "Step NN….png" image it doesn't know about yet
    /// (folders recorded before this file existed, or images dropped in by hand).
    static func load(from folder: URL) -> StepLog {
        var log = StepLog()
        let jsonURL = folder.appending(path: fileName)
        if let data = try? Data(contentsOf: jsonURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let stored = try? decoder.decode(StepLog.self, from: data) { log = stored }
        }
        if log.title.isEmpty { log.title = folder.lastPathComponent }

        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        let known = Set(log.steps.flatMap(\.files))
        for name in names.sorted() where !known.contains(name) {
            guard let number = stepNumber(in: name) else { continue }
            if let index = log.steps.firstIndex(where: { $0.number == number }) {
                log.steps[index].files.append(name)
                log.steps[index].files.sort(by: imageOrder)
            } else {
                let attributes = try? fm.attributesOfItem(atPath: folder.appending(path: name).path(percentEncoded: false))
                let date = (attributes?[.creationDate] as? Date) ?? .now
                log.steps.append(Entry(number: number, files: [name], time: date))
            }
        }
        // Drop images that were deleted in Finder.
        log.steps = log.steps.compactMap { entry in
            var entry = entry
            entry.files = entry.files.filter { fm.fileExists(atPath: folder.appending(path: $0).path(percentEncoded: false)) }
            return entry.files.isEmpty ? nil : entry
        }
        log.steps.sort { $0.number < $1.number }
        return log
    }

    func save(to folder: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: folder.appending(path: Self.fileName), options: .atomic)
    }

    /// A one-off report from hand-picked screenshots (in the order given). Not saved to steps.json.
    static func fromImages(_ urls: [URL], title: String) -> StepLog {
        var log = StepLog()
        log.title = title
        log.steps = urls.enumerated().map { index, url in
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            return Entry(number: index + 1, files: [url.lastPathComponent], time: date)
        }
        return log
    }

    /// True when the folder holds at least one Step Recorder screenshot.
    static func folderHasSteps(_ folder: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names.contains { stepNumber(in: $0) != nil }
    }

    /// The on-click image ("Step 07.png") before its after-click one ("Step 07 (after).png").
    static func imageOrder(_ a: String, _ b: String) -> Bool {
        let aExtra = a.contains("("), bExtra = b.contains("(")
        return aExtra == bExtra ? a < b : !aExtra
    }

    /// "Step 07.png" / "Step 07 (after).png" → 7.
    static func stepNumber(in fileName: String) -> Int? {
        guard fileName.hasPrefix("Step "), fileName.lowercased().hasSuffix(".png") else { return nil }
        let digits = fileName.dropFirst(5).prefix { $0.isNumber }
        return Int(digits)
    }

    // MARK: - Recording

    /// Called by the Step Recorder after each image is written.
    static func record(file: String, number: Int, time: Date, app: String?, window: String?, in folder: URL) {
        var log = load(from: folder)
        if let index = log.steps.firstIndex(where: { $0.number == number }) {
            log.steps[index].app = log.steps[index].app ?? app
            log.steps[index].window = log.steps[index].window ?? window
            log.steps[index].time = min(log.steps[index].time, time)
        } else {
            log.steps.append(Entry(number: number, files: [file], time: time, app: app, window: window))
            log.steps.sort { $0.number < $1.number }
        }
        log.save(to: folder)
    }

    /// App and window title under a click (Quartz global coordinates), front-most first.
    static func windowInfo(at quartzPoint: CGPoint) -> (app: String?, window: String?) {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return (nil, nil) }
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.contains(quartzPoint) else { continue }
            let app = info[kCGWindowOwnerName as String] as? String
            let title = (info[kCGWindowName as String] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return (app, title)
        }
        return (nil, nil)
    }

    /// Default note for a step, used when the tester left it blank.
    func autoNote(for entry: Entry) -> String {
        switch (entry.app, entry.window) {
        case let (app?, window?): L("คลิกใน \(app) (\(window))", "Click in \(app) (\(window))")
        case let (app?, nil): L("คลิกใน \(app)", "Click in \(app)")
        default: L("คลิก", "Click")
        }
    }
}

/// Overall outcome written in the report header.
enum StepResult: String, Codable, CaseIterable, Identifiable {
    case none, pass, fail, blocked

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: L("ไม่ระบุ", "Not set")
        case .pass: "Pass"
        case .fail: "Fail"
        case .blocked: "Blocked"
        }
    }
}
