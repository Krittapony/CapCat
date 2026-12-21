import Foundation
import CoreGraphics
import Vision

/// One line of text found in an image. `box` is in image pixels with a top-left origin.
struct RecognizedLine {
    let text: String
    let box: CGRect
    let candidate: RecognizedText
}

/// On-device OCR via Vision. Nothing leaves the Mac.
enum TextRecognizer {
    static func recognize(_ image: CGImage) async throws -> [RecognizedLine] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Language correction is ~15× slower with Thai and "fixes" error codes, order numbers and
        // identifiers into dictionary words — testers need exactly what's on screen.
        request.usesLanguageCorrection = AppSettings.shared.ocrDetailed

        // Prefer Thai + English; fall back to automatic detection if Thai isn't available.
        let wanted = [Locale.Language(identifier: "th-TH"), Locale.Language(identifier: "en-US")]
        let supported = request.supportedRecognitionLanguages
        let languages = wanted.filter { language in
            supported.contains { $0.languageCode == language.languageCode }
        }
        if languages.count == wanted.count {
            request.recognitionLanguages = languages
        } else {
            request.automaticallyDetectsLanguage = true
        }

        let observations = try await request.perform(on: image)
        let size = CGSize(width: image.width, height: image.height)
        return observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedLine(
                text: candidate.string,
                box: observation.boundingBox.toImageCoordinates(size, origin: .upperLeft),
                candidate: candidate
            )
        }
    }

    /// Joins lines in reading order: rows top-to-bottom, items in a row left-to-right.
    static func plainText(from lines: [RecognizedLine]) -> String {
        var rows: [[RecognizedLine]] = []
        for line in lines.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let last = rows.last?.last,
               abs(last.box.midY - line.box.midY) < min(last.box.height, line.box.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows
            .map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: "  ") }
            .joined(separator: "\n")
    }
}

/// Kinds of sensitive data the auto-blur can detect.
enum RedactionCategory: String, CaseIterable, Identifiable, Codable {
    case email
    case phone
    case creditCard
    case thaiID
    case ipAddress
    case url
    case keyword

    var id: String { rawValue }

    static let defaults: Set<RedactionCategory> = [.email, .phone, .creditCard, .thaiID, .keyword]

    var title: String {
        switch self {
        case .email: L("อีเมล", "Email")
        case .phone: L("เบอร์โทรศัพท์", "Phone number")
        case .creditCard: L("เลขบัตรเครดิต", "Credit card number")
        case .thaiID: L("เลขบัตรประชาชน", "Thai ID number")
        case .ipAddress: "IP Address"
        case .url: L("ลิงก์ / URL", "Link / URL")
        case .keyword: L("ข้อความหลังคำสำคัญ", "Text after keywords")
        }
    }

    var example: String {
        switch self {
        case .email: "tester@company.com"
        case .phone: "081-234-5678"
        case .creditCard: "4111 1111 1111 1111"
        case .thaiID: "1-2345-67890-12-1"
        case .ipAddress: "192.168.1.10"
        case .url: "https://staging.example.com/…"
        case .keyword: "Password: ••••"
        }
    }
}

/// Finds sensitive text in an image so it can be pixelated.
enum Redactor {
    static func sensitiveRects(in image: CGImage, categories: Set<RedactionCategory>, keywords: [String]) async -> [CGRect] {
        guard !categories.isEmpty, let lines = try? await TextRecognizer.recognize(image) else { return [] }
        let size = CGSize(width: image.width, height: image.height)
        let padding = max(3, CGFloat(image.width) / 600)

        var rects: [CGRect] = []
        for line in lines {
            for range in matches(in: line.text, categories: categories, keywords: keywords) {
                let box = line.candidate.boundingBox(for: range)?.boundingBox
                    .toImageCoordinates(size, origin: .upperLeft) ?? line.box
                rects.append(box.insetBy(dx: -padding, dy: -padding))
            }
        }
        return rects
    }

    static func matches(in text: String, categories: Set<RedactionCategory>, keywords: [String]) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        let whole = NSRange(text.startIndex..., in: text)

        func add(_ regex: NSRegularExpression?, validate: (String) -> Bool = { _ in true }) {
            regex?.enumerateMatches(in: text, range: whole) { match, _, _ in
                guard let match, let range = Range(match.range, in: text), validate(String(text[range])) else { return }
                ranges.append(range)
            }
        }

        if categories.contains(.email) { add(Patterns.email) }
        if categories.contains(.phone) {
            add(Patterns.thaiPhone)
            add(Patterns.phoneDetector)
        }
        if categories.contains(.creditCard) {
            add(Patterns.cardNumber) { isValidCard(digits(in: $0)) }
        }
        if categories.contains(.thaiID) {
            add(Patterns.thaiID) { isValidThaiID(digits(in: $0)) }
        }
        if categories.contains(.ipAddress) { add(Patterns.ipAddress) }
        if categories.contains(.url) { add(Patterns.linkDetector) }
        if categories.contains(.keyword) {
            for keyword in keywords {
                guard let found = text.range(of: keyword, options: .caseInsensitive) else { continue }
                // Blur the value after the label ("Password: abc" → blur "abc"), or the whole line if there's none.
                var valueStart = found.upperBound
                while valueStart < text.endIndex, " :=：-".contains(text[valueStart]) {
                    valueStart = text.index(after: valueStart)
                }
                ranges.append(valueStart < text.endIndex ? valueStart..<text.endIndex : text.startIndex..<text.endIndex)
            }
        }
        // Several detectors can match the same text (e.g. an email is also a link).
        return Array(Set(ranges))
    }

    private static func digits(in text: String) -> [Int] {
        text.compactMap(\.wholeNumberValue)
    }

    private static func isValidCard(_ digits: [Int]) -> Bool {
        guard (13...19).contains(digits.count) else { return false }
        var sum = 0
        for (index, digit) in digits.reversed().enumerated() {
            if index % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    private static func isValidThaiID(_ digits: [Int]) -> Bool {
        guard digits.count == 13 else { return false }
        let sum = (0..<12).reduce(0) { $0 + digits[$1] * (13 - $1) }
        return (11 - sum % 11) % 10 == digits[12]
    }

    private enum Patterns {
        static let email = try? NSRegularExpression(
            pattern: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: .caseInsensitive)
        static let thaiPhone = try? NSRegularExpression(
            pattern: #"(?<!\d)(?:\+66|0)[\s-]?\d{1,2}[\s-]?\d{3}[\s-]?\d{3,4}(?!\d)"#)
        static let cardNumber = try? NSRegularExpression(
            pattern: #"(?<!\d)(?:\d[ -]?){12,18}\d(?!\d)"#)
        static let thaiID = try? NSRegularExpression(
            pattern: #"(?<!\d)\d[ -]?\d{4}[ -]?\d{5}[ -]?\d{2}[ -]?\d(?!\d)"#)
        static let ipAddress = try? NSRegularExpression(
            pattern: #"(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])"#)
        static let phoneDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
        static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    }
}
