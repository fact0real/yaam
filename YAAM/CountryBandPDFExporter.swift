import AppKit
import CoreText
import UniformTypeIdentifiers

enum CountryBandPDFExporter {
    private static let pageSize = CGSize(width: 1008, height: 612) // US Legal, landscape
    private static let margin: CGFloat = 32
    private static let countryWidth: CGFloat = 175
    private static let bandWidth: CGFloat = 60
    private static let totalsWidth: CGFloat = 90
    private static let rowHeight: CGFloat = 21
    private static let bands = AmateurBandSettings.coreBands

    static func export(
        coverage: [CountryBandCoverage],
        continent: String,
        scope: String,
        search: String,
        to url: URL
    ) throws {
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw ExportError.couldNotCreatePDF
        }

        let filteredSearch = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let filterParts = [continent, scope, filteredSearch.isEmpty ? nil : "Search: \(filteredSearch)"]
            .compactMap { $0 }
        let subtitle = filterParts.joined(separator: "  ·  ")
        let rowsPerPage = 17
        let pageCount = max(1, Int(ceil(Double(coverage.count) / Double(rowsPerPage))))

        for pageIndex in 0..<pageCount {
            context.beginPDFPage([kCGPDFContextMediaBox as String: mediaBox] as CFDictionary)
            context.setFillColor(NSColor.white.cgColor)
            context.fill(mediaBox)

            drawText("Country Bands", x: margin, top: 28, size: 22, weight: .bold, color: hex(0x172B4D), context: context)
            drawText(subtitle, x: margin, top: 57, size: 10, weight: .regular, color: hex(0x596579), context: context)
            drawText(
                "Exported \(Date.now.formatted(date: .abbreviated, time: .shortened))",
                x: pageSize.width - margin - 188,
                top: 35,
                size: 8,
                weight: .regular,
                color: hex(0x7B8494),
                context: context
            )

            if pageIndex == 0 {
                drawSummary(coverage, in: context)
            } else {
                drawText("Country coverage · continued", x: margin, top: 91, size: 10, weight: .semibold, color: hex(0x596579), context: context)
            }

            let tableTop: CGFloat = 142
            drawTableHeader(top: tableTop, in: context)
            let start = pageIndex * rowsPerPage
            let end = min(start + rowsPerPage, coverage.count)
            for (offset, row) in coverage[start..<end].enumerated() {
                drawRow(row, index: start + offset, top: tableTop + 29 + CGFloat(offset) * rowHeight, in: context)
            }

            drawLegend(in: context)
            let footer = "YAAM  ·  DXCC entity × band coverage                                      Page \(pageIndex + 1) of \(pageCount)  ·  \(coverage.count) entities"
            drawText(footer, x: margin, top: 587, size: 8, weight: .regular, color: hex(0x778195), context: context)
            context.endPDFPage()
        }
        context.closePDF()
    }

    private static func drawSummary(_ rows: [CountryBandCoverage], in context: CGContext) {
        var confirmedSlots = 0
        var pendingSlots = 0
        var workedCountries = 0
        for row in rows {
            let confirmed = row.bands.filter { $0.state == .confirmed }.count
            let pending = row.bands.filter { $0.state == .worked }.count
            confirmedSlots += confirmed
            pendingSlots += pending
            if confirmed + pending > 0 { workedCountries += 1 }
        }
        let cards: [(String, String, UInt32)] = [
            ("ENTITIES SHOWN", "\(rows.count)", 0x2869B2),
            ("COUNTRIES WORKED", "\(workedCountries)", 0x2869B2),
            ("CONFIRMED SLOTS", "\(confirmedSlots)", 0x299653),
            ("PENDING SLOTS", "\(pendingSlots)", 0xD98621)
        ]
        let gap: CGFloat = 8
        let width = (pageSize.width - 2 * margin - gap * CGFloat(cards.count - 1)) / CGFloat(cards.count)
        for (index, card) in cards.enumerated() {
            let x = margin + CGFloat(index) * (width + gap)
            fillRect(CGRect(x: x, y: 84, width: width, height: 43), color: hex(card.2, alpha: 0.08), in: context)
            fillRect(CGRect(x: x, y: 84, width: 3, height: 43), color: hex(card.2), in: context)
            drawText(card.0, x: x + 10, top: 91, size: 7, weight: .bold, color: hex(0x717B8C), context: context)
            drawText(card.1, x: x + 10, top: 103, size: 15, weight: .bold, color: hex(card.2), context: context)
        }
    }

    private static func drawTableHeader(top: CGFloat, in context: CGContext) {
        fillRect(CGRect(x: margin, y: top, width: pageSize.width - 2 * margin, height: 29), color: hex(0xEDF1F7), in: context)
        drawText("DXCC ENTITY", x: margin + 8, top: top + 9, size: 8, weight: .bold, color: hex(0x536176), context: context)
        for (index, band) in bands.enumerated() {
            let x = margin + countryWidth + CGFloat(index) * bandWidth
            drawText(band.uppercased(), x: x, top: top + 10, size: 7, weight: .bold, color: hex(0x536176), centeredIn: CGRect(x: x, y: top + 5, width: bandWidth, height: 17), context: context)
        }
        drawText("C / P / N", x: margin + countryWidth + CGFloat(bands.count) * bandWidth, top: top + 10, size: 7, weight: .bold, color: hex(0x536176), centeredIn: CGRect(x: margin + countryWidth + CGFloat(bands.count) * bandWidth, y: top + 5, width: totalsWidth, height: 17), context: context)
    }

    private static func drawRow(_ row: CountryBandCoverage, index: Int, top: CGFloat, in context: CGContext) {
        let rowRect = CGRect(x: margin, y: top, width: pageSize.width - 2 * margin, height: rowHeight)
        fillRect(rowRect, color: index.isMultiple(of: 2) ? hex(0xFAFBFD) : .white, in: context)
        drawText(row.country, x: margin + 8, top: top + 6, size: 8, weight: .semibold, color: hex(0x26364D), context: context)
        let items = Dictionary(uniqueKeysWithValues: row.bands.map { ($0.band, $0) })
        for (column, band) in bands.enumerated() {
            let x = margin + countryWidth + CGFloat(column) * bandWidth
            let rect = CGRect(x: x + 3, y: top + 3, width: bandWidth - 6, height: rowHeight - 6)
            let item = items[band]
            let state = item?.state ?? .needed
            let background: NSColor
            let label: String
            switch state {
            case .confirmed:
                background = hex(0xDDF3E5)
                label = "✓ \(item?.qsoCount ?? 0)"
            case .worked:
                background = hex(0xFFF0D9)
                label = "◷ \(item?.qsoCount ?? 0)"
            case .needed:
                background = hex(0xEEF1F5)
                label = "—"
            }
            fillRect(rect, color: background, in: context)
            drawText(label, x: rect.minX, top: top + 6, size: 7, weight: .medium, color: hex(0x3B4A60), centeredIn: rect, context: context)
        }
        let confirmed = row.bands.filter { $0.state == .confirmed }.count
        let pending = row.bands.filter { $0.state == .worked }.count
        let needed = max(0, bands.count - confirmed - pending)
        let totalX = margin + countryWidth + CGFloat(bands.count) * bandWidth
        drawText("\(confirmed) / \(pending) / \(needed)", x: totalX, top: top + 6, size: 7, weight: .semibold, color: hex(0x536176), centeredIn: CGRect(x: totalX, y: top + 2, width: totalsWidth, height: rowHeight - 3), context: context)
        fillRect(CGRect(x: margin, y: top + rowHeight - 0.5, width: pageSize.width - 2 * margin, height: 0.5), color: hex(0xE7EAF0), in: context)
    }

    private static func drawLegend(in context: CGContext) {
        let y: CGFloat = 565
        let items: [(String, NSColor)] = [("Confirmed", hex(0xDDF3E5)), ("Worked · pending", hex(0xFFF0D9)), ("Needed", hex(0xEEF1F5))]
        var x = margin
        for (label, color) in items {
            fillRect(CGRect(x: x, y: y, width: 10, height: 9), color: color, in: context)
            drawText(label, x: x + 15, top: y + 1, size: 8, weight: .regular, color: hex(0x596579), context: context)
            x += label == "Worked · pending" ? 115 : 82
        }
        drawText("Cell value = logged QSOs on that country and band", x: 390, top: y + 1, size: 8, weight: .regular, color: hex(0x778195), context: context)
    }

    private static func drawText(_ value: String, x: CGFloat, top: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor, centeredIn rect: CGRect? = nil, context: CGContext) {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: attributes))
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let xPosition = rect.map { $0.midX - textWidth / 2 } ?? x
        let yPosition = pageSize.height - (rect.map { $0.midY + size * 0.34 } ?? (top + size))
        context.textPosition = CGPoint(x: xPosition, y: yPosition)
        CTLineDraw(line, context)
    }

    private static func fillRect(_ rect: CGRect, color: NSColor, in context: CGContext) {
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: rect.minX, y: pageSize.height - rect.maxY, width: rect.width, height: rect.height))
    }

    private static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            calibratedRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: alpha
        )
    }

    enum ExportError: LocalizedError {
        case couldNotCreatePDF
        var errorDescription: String? { "YAAM could not create the Country Bands PDF." }
    }
}
