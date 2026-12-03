import UIKit
import TermRemoteGhostty

/// CoreGraphics cell-grid renderer backed directly by `GhosttyTerminalFrame`.
final class GhosttyGridDrawView: UIView {
    private var terminalFrame: GhosttyTerminalFrame?
    private var renderedRevision = -1

    private let regularFont: UIFont
    private let boldFont: UIFont
    private let italicFont: UIFont
    private let boldItalicFont: UIFont
    private let cellWidth: CGFloat
    private let cellHeight: CGFloat
    private let horizontalPadding: CGFloat = 6
    private let verticalPadding: CGFloat = 6

    var intrinsicGridSize: CGSize {
        let cols = max(1, terminalFrame?.columns ?? 80)
        let rows = max(1, terminalFrame?.rows ?? 24)
        return CGSize(
            width: ceil(CGFloat(cols) * cellWidth + horizontalPadding * 2),
            height: ceil(CGFloat(rows) * cellHeight + verticalPadding * 2)
        )
    }

    override init(frame: CGRect) {
        let base = UIFont.monospacedSystemFont(ofSize: 13.0, weight: .regular)
        let bold = UIFont.monospacedSystemFont(ofSize: 13.0, weight: .semibold)
        let italicDesc = base.fontDescriptor.withSymbolicTraits([.traitItalic, .traitMonoSpace]) ?? base.fontDescriptor
        let boldItalicDesc = bold.fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic, .traitMonoSpace]) ?? bold.fontDescriptor
        self.regularFont = base
        self.boldFont = bold
        self.italicFont = UIFont(descriptor: italicDesc, size: 13.0)
        self.boldItalicFont = UIFont(descriptor: boldItalicDesc, size: 13.0)

        let sample = ("M" as NSString).size(withAttributes: [.font: base])
        self.cellWidth = max(6.5, ceil(sample.width * 2) / 2)
        self.cellHeight = max(15.0, ceil(base.lineHeight + 1.0))

        super.init(frame: frame)
        isOpaque = true
        contentMode = .redraw
        clearsContextBeforeDrawing = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(frame: GhosttyTerminalFrame, revision: Int) {
        guard revision != renderedRevision else { return }
        renderedRevision = revision
        terminalFrame = frame
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        guard let frame = terminalFrame else {
            UIColor(red: 0x14 / 255.0, green: 0x16 / 255.0, blue: 0x1B / 255.0, alpha: 1.0).setFill()
            ctx.fill(rect)
            return
        }

        let defaultBg = Self.uiColor(frame.defaultBackground)
        defaultBg.setFill()
        ctx.fill(rect)

        let totalRows = frame.grid.count
        guard totalRows > 0 else { return }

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
                    effectiveBg = cell.background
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
                let fgRGB = cell.isInverse ? cell.background : cell.foreground
                let fgAlpha: CGFloat = cell.isFaint ? 0.55 : 1.0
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

    private static func uiColor(_ rgb: GhosttyRGB, alpha: CGFloat = 1.0) -> UIColor {
        UIColor(
            red: CGFloat(rgb.r) / 255.0,
            green: CGFloat(rgb.g) / 255.0,
            blue: CGFloat(rgb.b) / 255.0,
            alpha: alpha
        )
    }
}
