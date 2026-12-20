import Foundation

/// Supported file viewer rendering modes inferred from a project file path or fenced code info string.
public enum ProjectFileFormat: String, Sendable, Equatable {
    case markdown
    case python
    case javascript
    case typescript
    case plain

    public static func detect(path: String) -> ProjectFileFormat {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return detect(extensionOrLanguage: ext)
    }

    public static func detect(extensionOrLanguage raw: String) -> ProjectFileFormat {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "md", "markdown", "mdx":
            return .markdown
        case "py", "pyi", "pyw", "python":
            return .python
        case "js", "jsx", "mjs", "cjs", "javascript":
            return .javascript
        case "ts", "tsx", "mts", "cts", "typescript":
            return .typescript
        default:
            return .plain
        }
    }

    /// Whether this format has a dedicated rendered/highlighted presentation in addition to raw source.
    public var supportsRenderedView: Bool {
        self != .plain
    }

    public var isCodeLanguage: Bool {
        self == .python || self == .javascript || self == .typescript
    }

    public var badgeLabel: String? {
        switch self {
        case .markdown: return "Markdown"
        case .python: return "Python"
        case .javascript: return "JavaScript"
        case .typescript: return "TypeScript"
        case .plain: return nil
        }
    }

    public var shortTag: String? {
        switch self {
        case .markdown: return "MD"
        case .python: return "PY"
        case .javascript: return "JS"
        case .typescript: return "TS"
        case .plain: return nil
        }
    }
}
