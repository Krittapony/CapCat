import AppKit
import ImageIO
import UniformTypeIdentifiers

/// The file types a Step Recorder report can be exported as.
enum StepReportFormat: String, CaseIterable, Identifiable {
    case word, excel, pdf, longImage

    var id: String { rawValue }
    var title: String {
        switch self {
        case .word: "Word"
        case .excel: "Excel"
        case .pdf: "PDF"
        case .longImage: L("ภาพยาว", "Long Image")
        }
    }
    var fileExtension: String {
        switch self {
        case .word: "docx"
        case .excel: "xlsx"
        case .pdf: "pdf"
        case .longImage: "png"
        }
    }
    var symbol: String {
        switch self {
        case .word: "doc.richtext"
        case .excel: "tablecells"
        case .pdf: "doc.text"
        case .longImage: "photo.stack"
        }
    }
}

/// Builds test-evidence reports (Word / Excel / PDF) from a Step Recorder folder.
/// Everything is generated in-app: .docx/.xlsx are Office Open XML written into a
/// plain ZIP, and PDF is drawn with Core Graphics. No third-party libraries.
enum StepReportExporter {
    /// Writes the report into `folder` and returns its URL.
    /// `screenshots`: the entries are hand-picked screenshots rather than recorded clicks
    /// ("Image 1, 2…" headings, file name instead of app/window, no automatic click note).
    static func export(_ log: StepLog, folder: URL, format: StepReportFormat, includeAfterImages: Bool,
                       screenshots: Bool = false) throws -> URL {
        let report = try Report(log: log, folder: folder, includeAfterImages: includeAfterImages, screenshots: screenshots)
        let base = FileNaming.sanitized(log.title.isEmpty ? folder.lastPathComponent : log.title)
        let url = folder.appending(path: "\(base.isEmpty ? "Steps" : base) Report.\(format.fileExtension)")
        let data: Data
        switch format {
        case .word: data = WordWriter.make(report)
        case .excel: data = ExcelWriter.make(report)
        case .pdf: data = PDFWriter.make(report)
        case .longImage: data = try LongImageWriter.make(report)
        }
        try data.write(to: url, options: .atomic)
        return url
    }
}

// MARK: - Report model shared by the writers

private struct ReportImage {
    let jpeg: Data
    let image: CGImage
    var width: Int { image.width }
    var height: Int { image.height }
}

private struct ReportStep {
    let number: Int
    /// "ขั้นตอนที่ 3" / "Step 3", or "ภาพที่ 3" / "Image 3" for hand-picked screenshots.
    let heading: String
    let time: String
    let place: String
    let note: String
    let images: [ReportImage]

    /// "21/12/2026 20:39:54   Safari (MARS Policy Inquiry)" for the grey line under a heading.
    var meta: String { [time, place].filter { !$0.isEmpty }.joined(separator: "     ") }
}

private struct Report {
    let title: String
    /// Label / value rows for the header block.
    let header: [(String, String)]
    let summary: String
    let steps: [ReportStep]
    var hasAfterImages: Bool { steps.contains { $0.images.count > 1 } }

    init(log: StepLog, folder: URL, includeAfterImages: Bool, screenshots: Bool) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "dd/MM/yyyy HH:mm:ss"

        title = log.title.isEmpty ? folder.lastPathComponent : log.title
        var rows: [(String, String)] = []
        if !log.testCase.isEmpty { rows.append((L("Test Case / Bug ID", "Test Case / Bug ID"), log.testCase)) }
        if !log.tester.isEmpty { rows.append((L("ผู้ทดสอบ", "Tester"), log.tester)) }
        if !log.environment.isEmpty { rows.append((L("Environment / Build", "Environment / Build"), log.environment)) }
        if log.result != .none { rows.append((L("ผลการทดสอบ", "Result"), log.result.title)) }
        if let first = log.steps.first?.time, let last = log.steps.last?.time {
            rows.append((screenshots ? L("เวลาที่ถ่าย", "Captured") : L("เวลาที่ทดสอบ", "Tested"),
                         L("\(formatter.string(from: first)) ถึง \(formatter.string(from: last))", "\(formatter.string(from: first)) to \(formatter.string(from: last))")))
        }
        rows.append(screenshots ? (L("จำนวนภาพ", "Images"), "\(log.steps.count)")
                                : (L("จำนวนขั้นตอน", "Steps"), "\(log.steps.count)"))
        header = rows
        summary = log.summary

        var steps: [ReportStep] = []
        for entry in log.steps {
            let files = includeAfterImages ? entry.files : Array(entry.files.prefix(1))
            let images = files.compactMap { Self.loadImage(folder.appending(path: $0)) }
            let place = screenshots
                ? (entry.files.first ?? "")
                : Self.place(app: entry.app, window: entry.window)
            let note = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            steps.append(ReportStep(number: entry.number,
                                    heading: screenshots ? L("ภาพที่ \(entry.number)", "Image \(entry.number)")
                                                         : L("ขั้นตอนที่ \(entry.number)", "Step \(entry.number)"),
                                    time: formatter.string(from: entry.time),
                                    place: place,
                                    note: note.isEmpty && !screenshots ? log.autoNote(for: entry) : note,
                                    images: images))
        }
        guard !steps.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        self.steps = steps
    }

    /// "Safari (MARS Policy Inquiry)", or just the app.
    static func place(app: String?, window: String?) -> String {
        switch (app, window) {
        case let (app?, window?): "\(app) (\(window))"
        case let (app?, nil): app
        case let (nil, window?): window
        default: ""
        }
    }

    /// Downscales to at most 1600 px and re-encodes as JPEG so reports stay small.
    static func loadImage(_ url: URL) -> ReportImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, scaled, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let jpegSource = CGImageSourceCreateWithData(data as CFData, nil),
              let jpegImage = CGImageSourceCreateImageAtIndex(jpegSource, 0, nil) else { return nil }
        return ReportImage(jpeg: data as Data, image: jpegImage)
    }
}

private extension String {
    /// Escapes text for use inside XML elements and attributes.
    var xmlEscaped: String {
        var out = ""
        out.reserveCapacity(count)
        for scalar in unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\n": out += "\n"
            case "\t": out += "\t"
            default:
                // XML 1.0 forbids most control characters.
                if scalar.value < 0x20 { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}

// MARK: - Word (.docx)

private enum WordWriter {
    /// Fonts that cover Thai and Latin on both Mac and Windows Word.
    static let font = "Tahoma"
    /// A4 with 2 cm margins: usable width in EMU (9638 twips).
    static let contentWidthEMU = 6_120_000
    static let maxImageHeightEMU = 5_000_000

    static func make(_ report: Report) -> Data {
        var body = ""
        var rels = ""
        var zip = ZipWriter()
        var imageIndex = 0

        body += paragraph(report.title, size: 34, bold: true, color: "E8650A", spacingAfter: 120)
        body += headerTable(report.header)
        if !report.summary.isEmpty {
            body += paragraph(L("สรุป", "Summary"), size: 24, bold: true, spacingBefore: 240)
            body += paragraph(report.summary, size: 21)
        }

        for step in report.steps {
            body += paragraph(step.heading, size: 26, bold: true,
                              color: "E8650A", spacingBefore: 360, keepNext: true)
            let meta = step.meta
            body += paragraph(meta, size: 17, color: "808080", keepNext: true)
            if !step.note.isEmpty {
                body += paragraph(step.note, size: 21, spacingAfter: 80, keepNext: !step.images.isEmpty)
            }
            for (offset, image) in step.images.enumerated() {
                imageIndex += 1
                let name = "image\(imageIndex).jpeg"
                zip.add("word/media/\(name)", image.jpeg)
                rels += "<Relationship Id=\"rIdImg\(imageIndex)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/\(name)\"/>"
                if offset > 0 { body += paragraph(L("หลังกด", "After click"), size: 17, color: "808080", keepNext: true) }
                body += picture(index: imageIndex, image: image)
            }
        }

        let document = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>\(body)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="567" w:footer="567" w:gutter="0"/></w:sectPr></w:body></w:document>
        """
        zip.add("[Content_Types].xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="jpeg" ContentType="image/jpeg"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
        """)
        zip.add("_rels/.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """)
        zip.add("word/_rels/document.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(rels)</Relationships>
        """)
        zip.add("word/document.xml", document)
        return zip.finish()
    }

    static func runProperties(size: Int, bold: Bool, color: String?) -> String {
        var p = "<w:rPr><w:rFonts w:ascii=\"\(font)\" w:hAnsi=\"\(font)\" w:eastAsia=\"\(font)\" w:cs=\"\(font)\"/>"
        if bold { p += "<w:b/><w:bCs/>" }
        if let color { p += "<w:color w:val=\"\(color)\"/>" }
        p += "<w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(size)\"/></w:rPr>"
        return p
    }

    /// One paragraph; line breaks in `text` become Word line breaks.
    static func paragraph(_ text: String, size: Int, bold: Bool = false, color: String? = nil,
                          spacingBefore: Int = 0, spacingAfter: Int = 60, keepNext: Bool = false) -> String {
        let runs = text.components(separatedBy: "\n").map { "<w:t xml:space=\"preserve\">\($0.xmlEscaped)</w:t>" }
            .joined(separator: "<w:br/>")
        return "<w:p><w:pPr>\(keepNext ? "<w:keepNext/>" : "")<w:spacing w:before=\"\(spacingBefore)\" w:after=\"\(spacingAfter)\"/></w:pPr><w:r>\(runProperties(size: size, bold: bold, color: color))\(runs)</w:r></w:p>"
    }

    static func headerTable(_ rows: [(String, String)]) -> String {
        let border = "w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"E0E0E0\""
        var xml = "<w:tbl><w:tblPr><w:tblW w:w=\"5000\" w:type=\"pct\"/><w:tblBorders><w:top \(border)/><w:left \(border)/><w:bottom \(border)/><w:right \(border)/><w:insideH \(border)/><w:insideV \(border)/></w:tblBorders><w:tblCellMar><w:left w:w=\"100\" w:type=\"dxa\"/><w:right w:w=\"100\" w:type=\"dxa\"/></w:tblCellMar></w:tblPr><w:tblGrid><w:gridCol w:w=\"2600\"/><w:gridCol w:w=\"7038\"/></w:tblGrid>"
        for (label, value) in rows {
            xml += "<w:tr>"
            xml += "<w:tc><w:tcPr><w:tcW w:w=\"2600\" w:type=\"dxa\"/><w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"FFF1E6\"/></w:tcPr>\(paragraph(label, size: 19, bold: true, spacingAfter: 40))</w:tc>"
            xml += "<w:tc><w:tcPr><w:tcW w:w=\"7038\" w:type=\"dxa\"/></w:tcPr>\(paragraph(value, size: 19, spacingAfter: 40))</w:tc>"
            xml += "</w:tr>"
        }
        return xml + "</w:tbl>"
    }

    static func picture(index: Int, image: ReportImage) -> String {
        var cx = contentWidthEMU
        var cy = Int(Double(cx) * Double(image.height) / Double(max(image.width, 1)))
        if cy > maxImageHeightEMU {
            cx = Int(Double(cx) * Double(maxImageHeightEMU) / Double(cy))
            cy = maxImageHeightEMU
        }
        return """
        <w:p><w:pPr><w:spacing w:before="0" w:after="120"/></w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(cx)" cy="\(cy)"/><wp:docPr id="\(index)" name="Picture \(index)"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="\(index)" name="image\(index).jpeg"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rIdImg\(index)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:ln w="9525"><a:solidFill><a:srgbClr val="D0D0D0"/></a:solidFill></a:ln></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
        """
    }
}

// MARK: - Excel (.xlsx)

private enum ExcelWriter {
    /// Screenshot size inside a cell, in pixels (Excel caps row height at 409 pt).
    static let imageWidthPx = 560.0
    static let maxImageHeightPx = 480.0
    static let emuPerPx = 9525

    static func make(_ report: Report) -> Data {
        var zip = ZipWriter()
        let afterColumn = report.hasAfterImages
        let lastColumn = afterColumn ? "F" : "E"
        var rows = ""
        var merges: [String] = []
        var anchors = ""
        var drawingRels = ""
        var row = 0
        var imageIndex = 0

        func cell(_ ref: String, _ text: String, style: Int) -> String {
            "<c r=\"\(ref)\" s=\"\(style)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(text.xmlEscaped)</t></is></c>"
        }

        // Title + header block (label in A, value merged B…last column).
        row += 1
        rows += "<row r=\"\(row)\" ht=\"26\" customHeight=\"1\">\(cell("A\(row)", report.title, style: 3))</row>"
        merges.append("A\(row):\(lastColumn)\(row)")
        for (label, value) in report.header {
            row += 1
            rows += "<row r=\"\(row)\">\(cell("A\(row)", label, style: 2))\(cell("B\(row)", value, style: 1))</row>"
            merges.append("B\(row):\(lastColumn)\(row)")
        }
        if !report.summary.isEmpty {
            row += 1
            rows += "<row r=\"\(row)\">\(cell("A\(row)", L("สรุป", "Summary"), style: 2))\(cell("B\(row)", report.summary, style: 1))</row>"
            merges.append("B\(row):\(lastColumn)\(row)")
        }
        row += 1 // blank spacer row

        // Table header.
        row += 1
        var headerCells = cell("A\(row)", L("ลำดับ", "No."), style: 2)
            + cell("B\(row)", L("เวลา", "Time"), style: 2)
            + cell("C\(row)", L("แอป / หน้าต่าง / ไฟล์", "App / Window / File"), style: 2)
            + cell("D\(row)", L("รายละเอียด", "Description"), style: 2)
            + cell("E\(row)", L("ภาพหน้าจอ", "Screenshot"), style: 2)
        if afterColumn { headerCells += cell("F\(row)", L("หลังกด", "After click"), style: 2) }
        rows += "<row r=\"\(row)\">\(headerCells)</row>"

        for step in report.steps {
            row += 1
            var tallest = 40.0
            for (offset, image) in step.images.prefix(2).enumerated() {
                imageIndex += 1
                var width = imageWidthPx
                var height = width * Double(image.height) / Double(max(image.width, 1))
                if height > maxImageHeightPx {
                    width *= maxImageHeightPx / height
                    height = maxImageHeightPx
                }
                tallest = max(tallest, height)
                let name = "image\(imageIndex).jpeg"
                zip.add("xl/media/\(name)", image.jpeg)
                drawingRels += "<Relationship Id=\"rId\(imageIndex)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/\(name)\"/>"
                anchors += """
                <xdr:oneCellAnchor><xdr:from><xdr:col>\(4 + offset)</xdr:col><xdr:colOff>57150</xdr:colOff><xdr:row>\(row - 1)</xdr:row><xdr:rowOff>57150</xdr:rowOff></xdr:from><xdr:ext cx="\(Int(width) * emuPerPx)" cy="\(Int(height) * emuPerPx)"/><xdr:pic><xdr:nvPicPr><xdr:cNvPr id="\(imageIndex + 1)" name="Picture \(imageIndex)"/><xdr:cNvPicPr><a:picLocks noChangeAspect="1"/></xdr:cNvPicPr></xdr:nvPicPr><xdr:blipFill><a:blip r:embed="rId\(imageIndex)"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill><xdr:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(Int(width) * emuPerPx)" cy="\(Int(height) * emuPerPx)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr></xdr:pic><xdr:clientData/></xdr:oneCellAnchor>
                """
            }
            // Pixels → points, plus a little padding.
            let height = min(409, tallest * 0.75 + 10)
            var cells = "<c r=\"A\(row)\" s=\"4\"><v>\(step.number)</v></c>"
                + cell("B\(row)", step.time, style: 1)
                + cell("C\(row)", step.place, style: 1)
                + cell("D\(row)", step.note, style: 1)
                + cell("E\(row)", "", style: 1)
            if afterColumn { cells += cell("F\(row)", "", style: 1) }
            rows += "<row r=\"\(row)\" ht=\"\(String(format: "%.1f", height))\" customHeight=\"1\">\(cells)</row>"
        }

        // Image column ≈ 560 px wide: Excel width units ≈ (px - 5) / 7.
        let imageColumnWidth = String(format: "%.1f", (imageWidthPx + 12 - 5) / 7)
        var cols = "<col min=\"1\" max=\"1\" width=\"9\" customWidth=\"1\"/><col min=\"2\" max=\"2\" width=\"20\" customWidth=\"1\"/><col min=\"3\" max=\"3\" width=\"28\" customWidth=\"1\"/><col min=\"4\" max=\"4\" width=\"42\" customWidth=\"1\"/><col min=\"5\" max=\"5\" width=\"\(imageColumnWidth)\" customWidth=\"1\"/>"
        if afterColumn { cols += "<col min=\"6\" max=\"6\" width=\"\(imageColumnWidth)\" customWidth=\"1\"/>" }
        let mergeXML = merges.isEmpty ? "" : "<mergeCells count=\"\(merges.count)\">" + merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined() + "</mergeCells>"

        zip.add("[Content_Types].xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="jpeg" ContentType="image/jpeg"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/><Override PartName="/xl/drawings/drawing1.xml" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/></Types>
        """)
        zip.add("_rels/.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>
        """)
        zip.add("xl/workbook.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Steps" sheetId="1" r:id="rId1"/></sheets></workbook>
        """)
        zip.add("xl/_rels/workbook.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>
        """)
        // Styles: 0 default · 1 wrapped text with border · 2 bold header on orange tint · 3 title · 4 centered bold number.
        zip.add("xl/styles.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="3"><font><sz val="11"/><name val="Tahoma"/></font><font><b/><sz val="11"/><name val="Tahoma"/></font><font><b/><sz val="16"/><color rgb="FFE8650A"/><name val="Tahoma"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFFFF1E6"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border><left style="thin"><color rgb="FFD9D9D9"/></left><right style="thin"><color rgb="FFD9D9D9"/></right><top style="thin"><color rgb="FFD9D9D9"/></top><bottom style="thin"><color rgb="FFD9D9D9"/></bottom><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="5"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf><xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf><xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment vertical="center"/></xf><xf numFmtId="0" fontId="1" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="top"/></xf></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>
        """)
        zip.add("xl/worksheets/sheet1.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheetViews><sheetView workbookViewId="0"/></sheetViews><sheetFormatPr defaultRowHeight="15"/><cols>\(cols)</cols><sheetData>\(rows)</sheetData>\(mergeXML)<pageMargins left="0.5" right="0.5" top="0.75" bottom="0.75" header="0.3" footer="0.3"/><drawing r:id="rId1"/></worksheet>
        """)
        zip.add("xl/worksheets/_rels/sheet1.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" Target="../drawings/drawing1.xml"/></Relationships>
        """)
        zip.add("xl/drawings/drawing1.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\(anchors)</xdr:wsDr>
        """)
        zip.add("xl/drawings/_rels/drawing1.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(drawingRels)</Relationships>
        """)
        return zip.finish()
    }
}

// MARK: - PDF

private enum PDFWriter {
    static let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89) // A4 in points
    static let margin: CGFloat = 40
    static let footerHeight: CGFloat = 24
    static let orange = NSColor(red: 0.91, green: 0.40, blue: 0.04, alpha: 1)

    static func make(_ report: Report) -> Data {
        let data = NSMutableData()
        var mediaBox = page
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox,
                                      [kCGPDFContextTitle: report.title, kCGPDFContextCreator: "CapCat"] as CFDictionary)
        else { return Data() }

        let width = page.width - margin * 2
        var pageNumber = 0
        var y: CGFloat = 0

        func beginPage() {
            if pageNumber > 0 { endPage() }
            pageNumber += 1
            context.beginPDFPage(nil)
            // Flip so y grows downward like a document.
            context.saveGState()
            context.translateBy(x: 0, y: page.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            y = margin
        }
        func endPage() {
            let footer = attributed("\(report.title)     " + L("หน้า \(pageNumber)", "Page \(pageNumber)"), size: 8, color: .gray)
            footer.draw(in: CGRect(x: margin, y: page.height - margin + 6, width: width, height: 14))
            context.restoreGState()
            context.endPDFPage()
        }
        func ensureSpace(_ height: CGFloat) {
            if y + height > page.height - margin - footerHeight { beginPage() }
        }
        @discardableResult
        func text(_ string: String, size: CGFloat, bold: Bool = false, color: NSColor = .black, gapAfter: CGFloat = 4) -> CGFloat {
            let value = attributed(string, size: size, bold: bold, color: color)
            let height = ceil(value.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                 options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
            ensureSpace(height)
            value.draw(with: CGRect(x: margin, y: y, width: width, height: height), options: [.usesLineFragmentOrigin, .usesFontLeading])
            y += height + gapAfter
            return height
        }

        let previous = NSGraphicsContext.current
        beginPage()

        text(report.title, size: 20, bold: true, color: orange, gapAfter: 10)
        // Header block: tinted label column + value column.
        let labelWidth: CGFloat = 140
        for (label, value) in report.header {
            let valueText = attributed(value, size: 10)
            let height = max(18, ceil(valueText.boundingRect(with: CGSize(width: width - labelWidth - 12, height: .greatestFiniteMagnitude),
                                                             options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 6)
            ensureSpace(height)
            NSColor(red: 1, green: 0.945, blue: 0.9, alpha: 1).setFill()
            CGRect(x: margin, y: y, width: labelWidth, height: height).fill()
            NSColor(white: 0.88, alpha: 1).setStroke()
            NSBezierPath(rect: CGRect(x: margin, y: y, width: width, height: height)).stroke()
            attributed(label, size: 10, bold: true).draw(with: CGRect(x: margin + 6, y: y + 3, width: labelWidth - 12, height: height),
                                                         options: [.usesLineFragmentOrigin, .usesFontLeading])
            valueText.draw(with: CGRect(x: margin + labelWidth + 6, y: y + 3, width: width - labelWidth - 12, height: height),
                           options: [.usesLineFragmentOrigin, .usesFontLeading])
            y += height
        }
        y += 12
        if !report.summary.isEmpty {
            text(L("สรุป", "Summary"), size: 12, bold: true)
            text(report.summary, size: 10, gapAfter: 12)
        }

        for step in report.steps {
            // Keep the heading on the same page as its (first) picture.
            let usable = page.height - margin * 2 - footerHeight
            let firstImageHeight = step.images.first.map { min(400, width * CGFloat($0.height) / CGFloat(max($0.width, 1))) } ?? 0
            ensureSpace(min(usable, 70 + firstImageHeight))
            y += 8
            text(step.heading, size: 13, bold: true, color: orange, gapAfter: 2)
            text(step.meta, size: 8.5, color: .gray, gapAfter: 3)
            if !step.note.isEmpty { text(step.note, size: 10.5, gapAfter: 6) }

            for (offset, image) in step.images.enumerated() {
                if offset > 0 { text(L("หลังกด", "After click"), size: 8.5, color: .gray, gapAfter: 3) }
                var size = CGSize(width: width, height: width * CGFloat(image.height) / CGFloat(max(image.width, 1)))
                let maxHeight: CGFloat = 400
                if size.height > maxHeight {
                    size = CGSize(width: size.width * maxHeight / size.height, height: maxHeight)
                }
                ensureSpace(size.height)
                let rect = CGRect(x: margin, y: y, width: size.width, height: size.height)
                NSImage(cgImage: image.image, size: size)
                    .draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSColor(white: 0.82, alpha: 1).setStroke()
                NSBezierPath(rect: rect).stroke()
                y += size.height + 10
            }
        }

        endPage()
        context.closePDF()
        NSGraphicsContext.current = previous
        return data as Data
    }

    static func attributed(_ string: String, size: CGFloat, bold: Bool = false, color: NSColor = .black) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
    }
}

// MARK: - Long image (.png)

/// Everything stacked into one tall picture: title + header, then each item's heading,
/// details and screenshot. Handy for pasting into chat or a ticket as a single image.
private enum LongImageWriter {
    static let width: CGFloat = 1200
    static let padding: CGFloat = 40
    /// PNG has no practical height limit, but keep memory sane (~1200 × 60000 px).
    static let maxHeight: CGFloat = 60_000

    static func make(_ report: Report) throws -> Data {
        let contentWidth = width - padding * 2

        // Pass 1 measures, pass 2 draws — same code, so the layout always matches.
        func layout(draw: Bool) -> CGFloat {
            var y = padding
            func text(_ string: String, size: CGFloat, bold: Bool = false, color: NSColor = .black, gapAfter: CGFloat = 6) {
                let value = PDFWriter.attributed(string, size: size, bold: bold, color: color)
                let height = ceil(value.boundingRect(with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                                                     options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
                if draw {
                    value.draw(with: CGRect(x: padding, y: y, width: contentWidth, height: height),
                               options: [.usesLineFragmentOrigin, .usesFontLeading])
                }
                y += height + gapAfter
            }

            text(report.title, size: 34, bold: true, color: PDFWriter.orange, gapAfter: 14)
            for (label, value) in report.header {
                text("\(label):  \(value)", size: 17, color: NSColor(white: 0.25, alpha: 1), gapAfter: 4)
            }
            if !report.summary.isEmpty {
                y += 6
                text(report.summary, size: 17, gapAfter: 4)
            }
            for step in report.steps {
                y += 26
                if draw {
                    PDFWriter.orange.withAlphaComponent(0.25).setFill()
                    CGRect(x: padding, y: y - 14, width: contentWidth, height: 2).fill()
                }
                text(step.heading, size: 24, bold: true, color: PDFWriter.orange, gapAfter: 2)
                text(step.meta, size: 14, color: .gray, gapAfter: 4)
                if !step.note.isEmpty { text(step.note, size: 18, gapAfter: 10) }
                for (offset, image) in step.images.enumerated() {
                    if offset > 0 { text(L("หลังกด", "After click"), size: 14, color: .gray, gapAfter: 4) }
                    let height = contentWidth * CGFloat(image.height) / CGFloat(max(image.width, 1))
                    if draw {
                        let rect = CGRect(x: padding, y: y, width: contentWidth, height: height)
                        NSImage(cgImage: image.image, size: rect.size)
                            .draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                        NSColor(white: 0.82, alpha: 1).setStroke()
                        NSBezierPath(rect: rect).stroke()
                    }
                    y += height + 12
                }
            }
            return y + padding
        }

        let height = min(maxHeight, ceil(layout(draw: false)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CocoaError(.fileWriteOutOfSpace) }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Flip so y grows downward.
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: 1, y: -1)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        _ = layout(draw: true)
        NSGraphicsContext.current = previous

        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

// MARK: - Minimal ZIP writer (stored, no compression)

/// Just enough of the ZIP format for Office files: entries are stored uncompressed
/// (images are already JPEG), with UTF-8 names and CRC-32 checksums.
private struct ZipWriter {
    private var output = Data()
    private var central = Data()
    private var count = 0

    mutating func add(_ path: String, _ text: String) {
        add(path, Data(text.utf8))
    }

    mutating func add(_ path: String, _ data: Data) {
        let name = Data(path.utf8)
        let crc = CRC32.checksum(data)
        let offset = UInt32(output.count)
        let (time, date) = Self.dosTimestamp()

        var local = Data()
        local.append(le32: 0x0403_4B50)
        local.append(le16: 20)          // version needed
        local.append(le16: 0x0800)      // UTF-8 names
        local.append(le16: 0)           // stored
        local.append(le16: time)
        local.append(le16: date)
        local.append(le32: crc)
        local.append(le32: UInt32(data.count))
        local.append(le32: UInt32(data.count))
        local.append(le16: UInt16(name.count))
        local.append(le16: 0)
        output.append(local)
        output.append(name)
        output.append(data)

        var entry = Data()
        entry.append(le32: 0x0201_4B50)
        entry.append(le16: 20)          // version made by
        entry.append(le16: 20)
        entry.append(le16: 0x0800)
        entry.append(le16: 0)
        entry.append(le16: time)
        entry.append(le16: date)
        entry.append(le32: crc)
        entry.append(le32: UInt32(data.count))
        entry.append(le32: UInt32(data.count))
        entry.append(le16: UInt16(name.count))
        entry.append(le16: 0)           // extra
        entry.append(le16: 0)           // comment
        entry.append(le16: 0)           // disk
        entry.append(le16: 0)           // internal attributes
        entry.append(le32: 0)           // external attributes
        entry.append(le32: offset)
        entry.append(name)
        central.append(entry)
        count += 1
    }

    mutating func finish() -> Data {
        let centralOffset = UInt32(output.count)
        output.append(central)
        var end = Data()
        end.append(le32: 0x0605_4B50)
        end.append(le16: 0)
        end.append(le16: 0)
        end.append(le16: UInt16(count))
        end.append(le16: UInt16(count))
        end.append(le32: UInt32(central.count))
        end.append(le32: centralOffset)
        end.append(le16: 0)
        output.append(end)
        return output
    }

    private static func dosTimestamp() -> (UInt16, UInt16) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: .now)
        let time = UInt16((c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2)
        let date = UInt16(max(0, (c.year ?? 1980) - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1))
        return (time, date)
    }
}

private enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { buffer in
            for byte in buffer {
                crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func append(le16 value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
    mutating func append(le32 value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
