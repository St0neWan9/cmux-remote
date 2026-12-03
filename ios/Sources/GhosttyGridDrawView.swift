import UIKit
import TermRemoteGhostty

/// CoreGraphics cell-grid renderer backed directly by `GhosttyTerminalFrame`.
final class GhosttyGridDrawView: UIView {
    private var terminalFrame: GhosttyTerminalFrame?
    private var renderedRevision = -1
    private var fallbackBackground: GhosttyRGB = .defaultBackground
    private var currentFontSize: CGFloat = 14.0

    private var regularFont: UIFont
    private var boldFont: UIFont
    private var italicFont: UIFont
    private var boldItalicFont: UIFont
    private(set) var cellWidth: CGFloat
    private(set) var cellHeight: CGFloat
    static let horizontalPadding: CGFloat = 8
    static let verticalPadding: CGFloat = 8

    var intrinsicGridSize: CGSize {
        let cols = max(1, terminalFrame?.columns ?? 80)
        let rows = max(1, terminalFrame?.rows ?? 24)
        return CGSize(
            width: ceil(CGFloat(cols) * cellWidth + Self.horizontalPadding * 2),
            height: ceil(CGFloat(rows) * cellHeight + Self.verticalPadding * 2)
        )
    }

    static func metrics(forFontSize size: CGFloat) -> (regular: UIFont, bold: UIFont, italic: UIFont, boldItalic: UIFont, cellWidth: CGFloat, cellHeight: CGFloat) {
        let clamped = min(max(size, 10.0), 22.0)
        let base = UIFont.monospacedSystemFont(ofSize: clamped, weight: .regular)
        let bold = UIFont.monospacedSystemFont(ofSize: clamped, weight: .semibold)
        let italicDesc = base.fontDescriptor.withSymbolicTraits([.traitItalic, .traitMonoSpace]) ?? base.fontDescriptor
        let boldItalicDesc = bold.fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic, .traitMonoSpace]) ?? bold.fontDescriptor
        let sample = ("M" as NSString).size(withAttributes: [.font: base])
        let cw = max(6.0, ceil(sample.width * 2) / 2)
        let ch = max(14.0, ceil(base.lineHeight + 2.0))
        return (base, bold, UIFont(descriptor: italicDesc, size: clamped), UIFont(descriptor: boldItalicDesc, size: clamped), cw, ch)
    }

    static func columnsFitting(viewportWidth: CGFloat, fontSize: CGFloat) -> Int {
        let m = metrics(forFontSize: fontSize)
        let usable = max(120, viewportWidth - horizontalPadding * 2 - 4)
        return min(max(Int(floor(usable / m.cellWidth)), 24), 240)
    }

    override init(frame: CGRect) {
        let m = Self.metrics(forFontSize: 14.0)
        self.regularFont = m.regular
        self.boldFont = m.bold
        self.italicFont = m.italic
        self.boldItalicFont = m.boldItalic
        self.cellWidth = m.cellWidth
        self.cellHeight = m.cellHeight

        super.init(frame: frame)
        isOpaque = true
        contentMode = .redraw
        clearsContextBeforeDrawing = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(frame: GhosttyTerminalFrame?, revision: Int, fallbackBackground: GhosttyRGB, fontSize: CGFloat) {
        let bgChanged = self.fallbackBackground != fallbackBackground
        let fontChanged = abs(self.currentFontSize - fontSize) > 0.1
        self.fallbackBackground = fallbackBackground
        if fontChanged {
            self.currentFontSize = fontSize
            let m = Self.metrics(forFontSize: fontSize)
            self.regularFont = m.regular
            self.boldFont = m.bold
            self.italicFont = m.italic
            self.boldItalicFont = m.boldItalic
            self.cellWidth = m.cellWidth
            self.cellHeight = m.cellHeight
        }
        if let frame {
            guard revision != renderedRevision || bgChanged || fontChanged else { return }
            renderedRevision = revision
            terminalFrame = frame
            setNeedsDisplay()
        } else if bgChanged || fontChanged {
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        guard let frame = terminalFrame else {
            Self.uiColor(fallbackBackground).setFill()
            ctx.fill(rect)
            return
        }

        let defaultBg = Self.uiColor(frame.defaultBackground)
        defaultBg.setFill()
        ctx.fill(rect)

        let totalRows = frame.grid.count
        guard totalRows > 0 else { return }

        let horizontalPadding = Self.horizontalPadding
        let verticalPadding = Self.verticalPadding
        let firstRow = max(0, Int(floor((rect.minY - verticalPadding) / cellHeight)))
        let lastRow = min(totalRows - 1, Int(ceil((rect.maxY - verticalPadding) / cellHeight)))
        guard firstRow <= lastRow else { return }

        // Pass 1: Draw cell backgrounds (coalescing contiguous spans per row).
        for rowIndex in firstRow...lastRow {
            let row = frame.grid[rowIndex]
            let y = verticalPadding + CGFloat(rowIndex) * cellHeight
            var runStartCol = -1
            var runColor: GhosttyRGB?

            func flushRun(endCol: Int) {
                guard runStartCol >= 0, let color = runColor else { return }
                let x = horizontalPadding + CGFloat(runStartCol) * cellWidth
                let width = CGFloat(endCol - runStartCol) * cellWidth
                Self.uiColor(color).setFill()
                ctx.fill(CGRect(x: x, y: y, width: width, height: cellHeight))
                runStartCol = -1
                runColor = nil
            }

            for col in 0..<row.count {
                let cell = row[col]
                let effectiveBg: GhosttyRGB?
                if cell.isInverse {
                    effectiveBg = cell.foreground
                } else if cell.hasExplicitBackground && cell.background != frame.defaultBackground {
                    effectiveBg = cell.background.adaptedBackground(forTerminalBackground: frame.defaultBackground)
                } else {
                    effectiveBg = nil
                }
                if effectiveBg == runColor { continue }
                flushRun(endCol: col)
                if let bg = effectiveBg {
                    runStartCol = col
                    runColor = bg
                }
            }
            flushRun(endCol: row.count)
        }

        // Pass 2: Draw glyphs and text decorations locked strictly to cell coordinates.
        for rowIndex in firstRow...lastRow {
            let row = frame.grid[rowIndex]
            let y = verticalPadding + CGFloat(rowIndex) * cellHeight
            for col in 0..<row.count {
                let cell = row[col]
                guard cell.width > 0 else { continue }
                let x = horizontalPadding + CGFloat(col) * cellWidth
                let spanWidth = CGFloat(cell.width) * cellWidth
                let effectiveBgRGB: GhosttyRGB
                if cell.isInverse {
                    effectiveBgRGB = cell.foreground
                } else if cell.hasExplicitBackground {
                    effectiveBgRGB = cell.background.adaptedBackground(forTerminalBackground: frame.defaultBackground)
                } else {
                    effectiveBgRGB = frame.defaultBackground
                }
                let rawFgRGB = cell.isInverse ? cell.background : cell.foreground
                let isBoxDrawing = Self.isBoxDrawingText(cell.text)
                let minRatio: Double = isBoxDrawing ? 1.8 : (cell.isFaint ? 2.6 : 4.2)
                let fgRGB = rawFgRGB.adjustedForContrast(against: effectiveBgRGB, minimumRatio: minRatio)
                let fgAlpha: CGFloat = cell.isFaint ? 0.65 : 1.0
                let fgColor = Self.uiColor(fgRGB, alpha: fgAlpha)

                if !cell.isInvisible && !cell.text.isEmpty && cell.text != " " {
                    let font = fontFor(bold: cell.isBold, italic: cell.isItalic)
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: fgColor
                    ]
                    (cell.text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
                }

                if cell.underlineStyle != 0 {
                    let lineColor = cell.underlineColor.map { Self.uiColor($0, alpha: fgAlpha) } ?? fgColor
                    drawUnderline(ctx: ctx, style: cell.underlineStyle, color: lineColor, x: x, y: y + cellHeight - 1.5, width: spanWidth)
                }
                if cell.isStrikethrough {
                    fgColor.setStroke()
                    ctx.setLineWidth(1.0)
                    let midY = y + cellHeight * 0.52
                    ctx.move(to: CGPoint(x: x, y: midY))
                    ctx.addLine(to: CGPoint(x: x + spanWidth, y: midY))
                    ctx.strokePath()
                }
                if cell.isOverline {
                    fgColor.setStroke()
                    ctx.setLineWidth(1.0)
                    ctx.move(to: CGPoint(x: x, y: y + 0.5))
                    ctx.addLine(to: CGPoint(x: x + spanWidth, y: y + 0.5))
                    ctx.strokePath()
                }
            }
        }

        // Pass 3: Draw terminal cursor.
        if frame.cursorVisible, let cx = frame.cursorX, let cy = frame.cursorY,
           cy >= firstRow && cy <= lastRow {
            let cursorCols: CGFloat = frame.cursorWideTail ? 2 : 1
            let x = horizontalPadding + CGFloat(cx) * cellWidth
            let y = verticalPadding + CGFloat(cy) * cellHeight
            let w = cursorCols * cellWidth
            let cursorColor = Self.uiColor(frame.cursorColor ?? frame.defaultForeground)

            switch frame.cursorShape {
            case .block:
                cursorColor.withAlphaComponent(0.72).setFill()
                ctx.fill(CGRect(x: x, y: y, width: w, height: cellHeight))
            case .blockHollow:
                cursorColor.setStroke()
                ctx.setLineWidth(1.2)
                ctx.stroke(CGRect(x: x + 0.6, y: y + 0.6, width: w - 1.2, height: cellHeight - 1.2))
            case .bar:
                cursorColor.setFill()
                ctx.fill(CGRect(x: x, y: y, width: 2.0, height: cellHeight))
            case .underline:
                cursorColor.setFill()
                ctx.fill(CGRect(x: x, y: y + cellHeight - 2.0, width: w, height: 2.0))
            }
        }
    }

    private func fontFor(bold: Bool, italic: Bool) -> UIFont {
        switch (bold, italic) {
        case (false, false): return regularFont
        case (true, false): return boldFont
        case (false, true): return italicFont
        case (true, true): return boldItalicFont
        }
    }

    private func drawUnderline(ctx: CGContext, style: UInt8, color: UIColor, x: CGFloat, y: CGFloat, width: CGFloat) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        color.setStroke()
        ctx.setLineWidth(1.0)
        switch style {
        case 2: // double
            ctx.move(to: CGPoint(x: x, y: y - 1.5))
            ctx.addLine(to: CGPoint(x: x + width, y: y - 1.5))
            ctx.move(to: CGPoint(x: x, y: y + 0.5))
            ctx.addLine(to: CGPoint(x: x + width, y: y + 0.5))
            ctx.strokePath()
        case 3: // curly
            let step: CGFloat = 3.0
            var curX = x
            var up = true
            ctx.move(to: CGPoint(x: curX, y: y))
            while curX < x + width {
                let nextX = min(x + width, curX + step)
                let ctrlY = up ? y - 2.0 : y + 1.5
                ctx.addQuadCurve(to: CGPoint(x: nextX, y: y), control: CGPoint(x: (curX + nextX) / 2, y: ctrlY))
                curX = nextX
                up.toggle()
            }
            ctx.strokePath()
        case 4: // dotted
            ctx.setLineDash(phase: 0, lengths: [1.5, 1.5])
            ctx.move(to: CGPoint(x: x, y: y))
            ctx.addLine(to: CGPoint(x: x + width, y: y))
            ctx.strokePath()
        case 5: // dashed
            ctx.setLineDash(phase: 0, lengths: [3.5, 2.0])
            ctx.move(to: CGPoint(x: x, y: y))
            ctx.addLine(to: CGPoint(x: x + width, y: y))
            ctx.strokePath()
        default: // single
            ctx.move(to: CGPoint(x: x, y: y))
            ctx.addLine(to: CGPoint(x: x + width, y: y))
            ctx.strokePath()
        }
    }

    private static func isBoxDrawingText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return text.unicodeScalars.allSatisfy { (0x2500...0x257F).contains($0.value) }
    }

    private static func uiColor(_ rgb: GhosttyRGB, alpha: CGFloat = 1.0) -> UIColor {
        UIColor(
            red: CGFloat(rgb.r) / 255.0,
            green: CGFloat(rgb.g) / 255.0,
            blue: CGFloat(rgb.b) / 255.0,
            alpha: alpha
        )
    }
}
