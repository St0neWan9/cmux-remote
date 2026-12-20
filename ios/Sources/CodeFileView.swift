import SwiftUI
import TermRemoteCore

/// Displays source files with optional syntax highlighting (Python, JavaScript, TypeScript)
/// and clean monospaced line numbers, respecting light and dark mode contrast.
struct CodeFileView: View {
    let text: String
    let format: ProjectFileFormat
    let highlighted: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let digits = max(2, String(lines.count).count)
        let rendered = highlighted && format.isCodeLanguage
            ? Self.highlightedAttributedString(for: text, format: format, colorScheme: colorScheme)
            : AttributedString(text)

        HStack(alignment: .top, spacing: 10) {
            Text((1...max(1, lines.count)).map { String($0) }.joined(separator: "\n"))
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .frame(minWidth: CGFloat(digits) * 8 + 4, alignment: .trailing)
                .accessibilityHidden(true)

            Rectangle()
                .fill(Color(uiColor: .separator).opacity(0.45))
                .frame(width: 1)
                .accessibilityHidden(true)

            Text(rendered)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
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
            var segment = AttributedString(String(source[token.range]))
            if let color = color(for: token.kind, scheme: colorScheme) {
                segment.foregroundColor = color
            }
            if token.kind == .keyword {
                segment.inlinePresentationIntent = .stronglyEmphasized
            }
            result.append(segment)
        }
        return result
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
