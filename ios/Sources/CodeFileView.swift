import SwiftUI
import TermRemoteCore

/// Displays source files edge-to-edge with optional syntax highlighting (Python, JavaScript, TypeScript)
/// and per-line monospaced line numbers that stay aligned even when long lines wrap.
struct CodeFileView: View {
    let text: String
    let format: ProjectFileFormat
    let highlighted: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let lines = Self.highlightedLines(
            for: text,
            format: format,
            colorScheme: colorScheme,
            highlighted: highlighted && format.isCodeLanguage
        )
        let digits = max(2, String(max(1, lines.count)).count)
        let gutterWidth = CGFloat(digits) * 7.5 + 8

        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .top, spacing: 0) {
                    Text("\(index + 1)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color.secondary.opacity(0.8))
                        .multilineTextAlignment(.trailing)
                        .lineLimit(1)
                        .frame(width: gutterWidth, alignment: .trailing)
                        .padding(.leading, 6)
                        .padding(.trailing, 8)
                        .padding(.vertical, 1.5)
                        .accessibilityHidden(true)

                    Rectangle()
                        .fill(Color(uiColor: .separator).opacity(0.32))
                        .frame(width: 0.5)
                        .accessibilityHidden(true)

                    Text(line.characters.isEmpty ? AttributedString(" ") : line)
                        .font(.system(size: 12.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 8)
                        .padding(.trailing, 10)
                        .padding(.vertical, 1.5)
                }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("project.code")
    }

    static func highlightedAttributedString(
        for source: String,
        format: ProjectFileFormat,
        colorScheme: ColorScheme
    ) -> AttributedString {
        let tokens = CodeSyntaxHighlighter().tokenize(source, format: format)
        var result = AttributedString()
        for token in tokens {
            result.append(styledSegment(String(source[token.range]), kind: token.kind, colorScheme: colorScheme))
        }
        return result
    }

    /// Tokenizes once across the full file so multi-line strings and block comments stay accurate,
    /// then slices the styled tokens cleanly per line for aligned line numbers and lazy rendering.
    static func highlightedLines(
        for source: String,
        format: ProjectFileFormat,
        colorScheme: ColorScheme,
        highlighted: Bool
    ) -> [AttributedString] {
        guard highlighted && format.isCodeLanguage else {
            return source.split(separator: "\n", omittingEmptySubsequences: false).map {
                AttributedString(String($0))
            }
        }
        let tokens = CodeSyntaxHighlighter().tokenize(source, format: format)
        var lines: [AttributedString] = []
        var current = AttributedString()
        for token in tokens {
            let raw = source[token.range]
            var start = raw.startIndex
            while start < raw.endIndex {
                if let newline = raw[start...].firstIndex(of: "\n") {
                    if start < newline {
                        current.append(styledSegment(String(raw[start..<newline]), kind: token.kind, colorScheme: colorScheme))
                    }
                    lines.append(current)
                    current = AttributedString()
                    start = raw.index(after: newline)
                } else {
                    current.append(styledSegment(String(raw[start..<raw.endIndex]), kind: token.kind, colorScheme: colorScheme))
                    break
                }
            }
        }
        lines.append(current)
        return lines
    }

    private static func styledSegment(
        _ text: String,
        kind: CodeSyntaxHighlighter.TokenKind,
        colorScheme: ColorScheme
    ) -> AttributedString {
        var segment = AttributedString(text)
        if let color = color(for: kind, scheme: colorScheme) {
            segment.foregroundColor = color
        }
        if kind == .keyword {
            segment.inlinePresentationIntent = .stronglyEmphasized
        }
        return segment
    }

    private static func color(for kind: CodeSyntaxHighlighter.TokenKind, scheme: ColorScheme) -> Color? {
        let dark = scheme == .dark
        switch kind {
        case .plain:
            return nil
        case .keyword:
            return dark ? Color(red: 0.77, green: 0.56, blue: 0.98) : Color(red: 0.58, green: 0.16, blue: 0.67)
        case .type:
            return dark ? Color(red: 0.45, green: 0.78, blue: 0.96) : Color(red: 0.05, green: 0.43, blue: 0.58)
        case .string:
            return dark ? Color(red: 0.54, green: 0.85, blue: 0.57) : Color(red: 0.11, green: 0.49, blue: 0.22)
        case .comment:
            return dark ? Color(red: 0.58, green: 0.62, blue: 0.56) : Color(red: 0.41, green: 0.45, blue: 0.39)
        case .number:
            return dark ? Color(red: 0.95, green: 0.69, blue: 0.42) : Color(red: 0.72, green: 0.36, blue: 0.04)
        case .decorator:
            return dark ? Color(red: 0.94, green: 0.80, blue: 0.45) : Color(red: 0.61, green: 0.40, blue: 0.05)
        case .function:
            return dark ? Color(red: 0.55, green: 0.71, blue: 1.00) : Color(red: 0.14, green: 0.35, blue: 0.78)
        }
    }
}
