import Foundation

/// Fast, bounded single-pass syntax tokenizer for Python, JavaScript, and TypeScript source files.
///
/// Produces non-overlapping styled spans covering the original string without external dependencies
/// or regex backtracking, and falls back to plain text above ``maxHighlightedBytes``.
public struct CodeSyntaxHighlighter: Sendable {
    public static let maxHighlightedBytes = 200_000

    public enum TokenKind: Sendable, Equatable {
        case plain
        case keyword
        case type
        case string
        case comment
        case number
        case decorator
        case function
    }

    public struct Token: Sendable, Equatable {
        public let kind: TokenKind
        public let range: Range<String.Index>

        public init(kind: TokenKind, range: Range<String.Index>) {
            self.kind = kind
            self.range = range
        }
    }

    public init() {}

    public func tokenize(_ source: String, format: ProjectFileFormat) -> [Token] {
        guard !source.isEmpty else { return [] }
        guard format.isCodeLanguage, source.utf8.count <= Self.maxHighlightedBytes else {
            return [Token(kind: .plain, range: source.startIndex..<source.endIndex)]
        }

        let isPython = format == .python
        let keywords: Set<String>
        let types: Set<String>
        switch format {
        case .python:
            keywords = Self.pythonKeywords
            types = Self.pythonTypes
        case .javascript:
            keywords = Self.jsKeywords
            types = Self.jsTypes
        case .typescript:
            keywords = Self.tsKeywords
            types = Self.tsTypes
        default:
            return [Token(kind: .plain, range: source.startIndex..<source.endIndex)]
        }

        var tokens: [Token] = []
        var plainStart: String.Index?
        var i = source.startIndex
        let end = source.endIndex

        func flushPlain(upTo limit: String.Index) {
            if let start = plainStart, start < limit {
                tokens.append(Token(kind: .plain, range: start..<limit))
            }
            plainStart = nil
        }

        func emit(_ kind: TokenKind, _ range: Range<String.Index>) {
            flushPlain(upTo: range.lowerBound)
            tokens.append(Token(kind: kind, range: range))
        }

        while i < end {
            let ch = source[i]

            // 1. Line comments: `#` in Python, `//` in JS/TS.
            if isPython && ch == "#" {
                let start = i
                i = advanceToLineEnd(source, from: i)
                emit(.comment, start..<i)
                continue
            }
            if !isPython && ch == "/" {
                let next = source.index(after: i)
                if next < end && source[next] == "/" {
                    let start = i
                    i = advanceToLineEnd(source, from: i)
                    emit(.comment, start..<i)
                    continue
                }
                if next < end && source[next] == "*" {
                    let start = i
                    i = advanceBlockComment(source, from: source.index(after: next))
                    emit(.comment, start..<i)
                    continue
                }
            }

            // 2. Python string prefixes (`f"..."`, `r'...'`, `b"""..."""`, `fr"..."`, etc.).
            if isPython, let stringEnd = scanPythonPrefixedString(source, from: i) {
                emit(.string, i..<stringEnd)
                i = stringEnd
                continue
            }

            // 3. Quoted strings (`"""`, `'''`, `"`, `'`, and JS/TS template `` ` ``).
            if ch == "\"" || ch == "'" || (!isPython && ch == "`") {
                let start = i
                if isPython, let tripleEnd = scanTripleQuote(source, from: i, quote: ch) {
                    emit(.string, start..<tripleEnd)
                    i = tripleEnd
                    continue
                }
                i = advanceQuoted(source, from: i, quote: ch, allowMultiline: !isPython && ch == "`")
                emit(.string, start..<i)
                continue
            }

            // 4. Decorators (`@name` / `@pkg.decorator` in Python and TypeScript).
            if ch == "@" {
                let next = source.index(after: i)
                if next < end && isIdentifierStart(source[next]) {
                    let start = i
                    var cursor = next
                    while cursor < end && (isIdentifierPart(source[cursor]) || source[cursor] == ".") {
                        cursor = source.index(after: cursor)
                    }
                    emit(.decorator, start..<cursor)
                    i = cursor
                    continue
                }
            }

            // 5. Numeric literals (`0x...`, `0b...`, `0o...`, `1_000.5e-3`, `123n`).
            if ch.isASCII && ch.isNumber {
                let start = i
                i = advanceNumber(source, from: i)
                emit(.number, start..<i)
                continue
            }

            // 6. Identifiers -> keyword / built-in type / function call / plain.
            if isIdentifierStart(ch) {
                let start = i
                var cursor = source.index(after: i)
                while cursor < end && isIdentifierPart(source[cursor]) {
                    cursor = source.index(after: cursor)
                }
                let word = String(source[start..<cursor])
                if keywords.contains(word) {
                    emit(.keyword, start..<cursor)
                } else if types.contains(word) {
                    emit(.type, start..<cursor)
                } else if nextNonSpace(source, from: cursor) == "(" {
                    emit(.function, start..<cursor)
                } else if plainStart == nil {
                    plainStart = start
                }
                i = cursor
                continue
            }

            if plainStart == nil { plainStart = i }
            i = source.index(after: i)
        }

        flushPlain(upTo: end)
        return tokens
    }

    private func advanceToLineEnd(_ s: String, from start: String.Index) -> String.Index {
        var cursor = start
        while cursor < s.endIndex && s[cursor] != "\n" {
            cursor = s.index(after: cursor)
        }
        return cursor
    }

    private func advanceBlockComment(_ s: String, from start: String.Index) -> String.Index {
        var cursor = start
        while cursor < s.endIndex {
            if s[cursor] == "*" {
                let next = s.index(after: cursor)
                if next < s.endIndex && s[next] == "/" {
                    return s.index(after: next)
                }
            }
            cursor = s.index(after: cursor)
        }
        return s.endIndex
    }

    private func scanPythonPrefixedString(_ s: String, from start: String.Index) -> String.Index? {
        var cursor = start
        var prefixCount = 0
        while cursor < s.endIndex && prefixCount < 2 {
            let c = s[cursor]
            if c == "r" || c == "R" || c == "f" || c == "F" || c == "b" || c == "B" || c == "u" || c == "U" {
                cursor = s.index(after: cursor)
                prefixCount += 1
            } else {
                break
            }
        }
        guard prefixCount > 0, cursor < s.endIndex else { return nil }
        let quote = s[cursor]
        guard quote == "\"" || quote == "'" else { return nil }
        if let triple = scanTripleQuote(s, from: cursor, quote: quote) {
            return triple
        }
        return advanceQuoted(s, from: cursor, quote: quote, allowMultiline: false)
    }

    private func scanTripleQuote(_ s: String, from start: String.Index, quote: Character) -> String.Index? {
        let i1 = s.index(after: start)
        guard i1 < s.endIndex && s[i1] == quote else { return nil }
        let i2 = s.index(after: i1)
        guard i2 < s.endIndex && s[i2] == quote else { return nil }
        var cursor = s.index(after: i2)
        while cursor < s.endIndex {
            let c = s[cursor]
            if c == "\\" {
                let escaped = s.index(after: cursor)
                cursor = escaped < s.endIndex ? s.index(after: escaped) : s.endIndex
                continue
            }
            if c == quote {
                let n1 = s.index(after: cursor)
                if n1 < s.endIndex && s[n1] == quote {
                    let n2 = s.index(after: n1)
                    if n2 < s.endIndex && s[n2] == quote {
                        return s.index(after: n2)
                    }
                }
            }
            cursor = s.index(after: cursor)
        }
        return s.endIndex
    }

    private func advanceQuoted(_ s: String, from start: String.Index, quote: Character, allowMultiline: Bool) -> String.Index {
        var cursor = s.index(after: start)
        while cursor < s.endIndex {
            let c = s[cursor]
            if c == "\\" {
                let escaped = s.index(after: cursor)
                cursor = escaped < s.endIndex ? s.index(after: escaped) : s.endIndex
                continue
            }
            if c == quote {
                return s.index(after: cursor)
            }
            if !allowMultiline && c == "\n" {
                return cursor
            }
            cursor = s.index(after: cursor)
        }
        return s.endIndex
    }

    private func advanceNumber(_ s: String, from start: String.Index) -> String.Index {
        var cursor = start
        while cursor < s.endIndex {
            let c = s[cursor]
            if c.isASCII && (c.isLetter || c.isNumber || c == "_" || c == ".") {
                cursor = s.index(after: cursor)
            } else {
                break
            }
        }
        return cursor
    }

    private func nextNonSpace(_ s: String, from start: String.Index) -> Character? {
        var cursor = start
        while cursor < s.endIndex {
            let c = s[cursor]
            if c == " " || c == "\t" {
                cursor = s.index(after: cursor)
            } else {
                return c
            }
        }
        return nil
    }

    private func isIdentifierStart(_ ch: Character) -> Bool {
        ch == "_" || ch == "$" || (ch.isASCII && ch.isLetter)
    }

    private func isIdentifierPart(_ ch: Character) -> Bool {
        ch == "_" || ch == "$" || (ch.isASCII && (ch.isLetter || ch.isNumber))
    }

    private static let pythonKeywords: Set<String> = [
        "False", "None", "True", "and", "as", "assert", "async", "await", "break",
        "case", "class", "continue", "def", "del", "elif", "else", "except", "finally",
        "for", "from", "global", "if", "import", "in", "is", "lambda", "match",
        "nonlocal", "not", "or", "pass", "raise", "return", "try", "while", "with", "yield"
    ]

    private static let pythonTypes: Set<String> = [
        "int", "float", "str", "bool", "bytes", "list", "dict", "set", "tuple", "object",
        "Any", "Optional", "Union", "List", "Dict", "Set", "Tuple", "Callable", "Iterable",
        "Sequence", "Mapping", "Literal", "Final", "TypedDict", "Protocol", "Self", "Exception"
    ]

    private static let jsKeywords: Set<String> = [
        "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger",
        "default", "delete", "do", "else", "export", "extends", "false", "finally", "for",
        "from", "function", "get", "if", "import", "in", "instanceof", "let", "new", "null",
        "of", "return", "set", "static", "super", "switch", "this", "throw", "true", "try",
        "typeof", "undefined", "var", "void", "while", "with", "yield"
    ]

    private static let tsKeywords: Set<String> = jsKeywords.union([
        "abstract", "as", "asserts", "declare", "enum", "implements", "infer", "interface",
        "is", "keyof", "module", "namespace", "override", "private", "protected", "public",
        "readonly", "satisfies", "type"
    ])

    private static let jsTypes: Set<String> = [
        "Array", "BigInt", "Boolean", "Date", "Error", "Function", "JSON", "Map", "Math",
        "Number", "Object", "Promise", "RegExp", "Set", "String", "Symbol", "WeakMap", "WeakSet",
        "Uint8Array", "URL", "Response", "Request", "console", "window", "document"
    ]

    private static let tsTypes: Set<String> = jsTypes.union([
        "any", "boolean", "never", "number", "object", "string", "symbol", "unknown",
        "Partial", "Required", "Readonly", "Record", "Pick", "Omit", "Exclude", "Extract",
        "NonNullable", "ReturnType", "Parameters", "Awaited"
    ])
}
