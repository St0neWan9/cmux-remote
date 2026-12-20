package dev.trenta.termremote.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight

/** Supported file viewer rendering formats inferred from a relative path or Markdown fence info string. */
enum class ProjectFileFormat {
    Markdown,
    Python,
    JavaScript,
    TypeScript,
    Plain;

    val supportsRenderedView: Boolean get() = this != Plain
    val isCodeLanguage: Boolean get() = this == Python || this == JavaScript || this == TypeScript

    val badgeLabel: String?
        get() = when (this) {
            Markdown -> "Markdown"
            Python -> "Python"
            JavaScript -> "JavaScript"
            TypeScript -> "TypeScript"
            Plain -> null
        }

    val shortTag: String?
        get() = when (this) {
            Markdown -> "MD"
            Python -> "PY"
            JavaScript -> "JS"
            TypeScript -> "TS"
            Plain -> null
        }

    companion object {
        fun detectPath(path: String): ProjectFileFormat {
            val fileName = path.substringAfterLast('/')
            val dot = fileName.lastIndexOf('.')
            if (dot < 0 || dot == fileName.lastIndex) return Plain
            return detectLanguage(fileName.substring(dot + 1))
        }

        fun detectLanguage(raw: String): ProjectFileFormat = when (raw.trim().lowercase()) {
            "md", "markdown", "mdx" -> Markdown
            "py", "pyi", "pyw", "python" -> Python
            "js", "jsx", "mjs", "cjs", "javascript" -> JavaScript
            "ts", "tsx", "mts", "cts", "typescript" -> TypeScript
            else -> Plain
        }
    }
}

/**
 * Fast, bounded single-pass syntax highlighter for Python, JavaScript, and TypeScript.
 * Mirrors the iOS `CodeSyntaxHighlighter` token classes and falls back to plain text above [MAX_HIGHLIGHTED_CHARS].
 */
object CodeSyntaxHighlighter {
    const val MAX_HIGHLIGHTED_CHARS = 200_000

    enum class TokenKind {
        Plain, Keyword, Type, StringLiteral, Comment, Number, Decorator, Function,
    }

    data class Token(val kind: TokenKind, val start: Int, val end: Int)

    fun tokenize(source: String, format: ProjectFileFormat): List<Token> {
        if (source.isEmpty()) return emptyList()
        if (!format.isCodeLanguage || source.length > MAX_HIGHLIGHTED_CHARS) {
            return listOf(Token(TokenKind.Plain, 0, source.length))
        }

        val isPython = format == ProjectFileFormat.Python
        val keywords = when (format) {
            ProjectFileFormat.Python -> PYTHON_KEYWORDS
            ProjectFileFormat.JavaScript -> JS_KEYWORDS
            ProjectFileFormat.TypeScript -> TS_KEYWORDS
            else -> emptySet()
        }
        val types = when (format) {
            ProjectFileFormat.Python -> PYTHON_TYPES
            ProjectFileFormat.JavaScript -> JS_TYPES
            ProjectFileFormat.TypeScript -> TS_TYPES
            else -> emptySet()
        }

        val tokens = ArrayList<Token>()
        var plainStart = -1
        var i = 0
        val n = source.length

        fun flushPlain(limit: Int) {
            if (plainStart in 0 until limit) {
                tokens.add(Token(TokenKind.Plain, plainStart, limit))
            }
            plainStart = -1
        }

        fun emit(kind: TokenKind, start: Int, end: Int) {
            flushPlain(start)
            tokens.add(Token(kind, start, end))
        }

        while (i < n) {
            val ch = source[i]

            if (isPython && ch == '#') {
                val end = advanceToLineEnd(source, i)
                emit(TokenKind.Comment, i, end)
                i = end
                continue
            }
            if (!isPython && ch == '/' && i + 1 < n) {
                if (source[i + 1] == '/') {
                    val end = advanceToLineEnd(source, i)
                    emit(TokenKind.Comment, i, end)
                    i = end
                    continue
                }
                if (source[i + 1] == '*') {
                    val end = advanceBlockComment(source, i + 2)
                    emit(TokenKind.Comment, i, end)
                    i = end
                    continue
                }
            }

            if (isPython) {
                val prefixedEnd = scanPythonPrefixedString(source, i)
                if (prefixedEnd != null) {
                    emit(TokenKind.StringLiteral, i, prefixedEnd)
                    i = prefixedEnd
                    continue
                }
            }

            if (ch == '"' || ch == '\'' || (!isPython && ch == '`')) {
                val end = if (isPython) {
                    scanTripleQuote(source, i, ch) ?: advanceQuoted(source, i, ch, allowMultiline = false)
                } else {
                    advanceQuoted(source, i, ch, allowMultiline = ch == '`')
                }
                emit(TokenKind.StringLiteral, i, end)
                i = end
                continue
            }

            if (ch == '@' && i + 1 < n && isIdentStart(source[i + 1])) {
                var end = i + 1
                while (end < n && (isIdentPart(source[end]) || source[end] == '.')) end++
                emit(TokenKind.Decorator, i, end)
                i = end
                continue
            }

            if (ch in '0'..'9') {
                var end = i + 1
                while (end < n && (source[end].isLetterOrDigit() || source[end] == '_' || source[end] == '.')) end++
                emit(TokenKind.Number, i, end)
                i = end
                continue
            }

            if (isIdentStart(ch)) {
                var end = i + 1
                while (end < n && isIdentPart(source[end])) end++
                val word = source.substring(i, end)
                when {
                    word in keywords -> emit(TokenKind.Keyword, i, end)
                    word in types -> emit(TokenKind.Type, i, end)
                    nextNonSpace(source, end) == '(' -> emit(TokenKind.Function, i, end)
                    else -> if (plainStart < 0) plainStart = i
                }
                i = end
                continue
            }

            if (plainStart < 0) plainStart = i
            i++
        }

        flushPlain(n)
        return tokens
    }

    fun highlight(source: String, format: ProjectFileFormat, darkTheme: Boolean): AnnotatedString {
        val tokens = tokenize(source, format)
        return buildAnnotatedString {
            append(source)
            for (token in tokens) {
                val style = spanStyle(token.kind, darkTheme) ?: continue
                addStyle(style, token.start, token.end)
            }
        }
    }

    /** Tokenizes once across the full file so multi-line strings/comments stay intact, then slices per line. */
    fun highlightLines(
        source: String,
        format: ProjectFileFormat,
        darkTheme: Boolean,
        highlighted: Boolean,
    ): List<AnnotatedString> {
        if (!highlighted || !format.isCodeLanguage) {
            return source.split('\n').map { AnnotatedString(it) }
        }
        val tokens = tokenize(source, format)
        val lines = ArrayList<AnnotatedString>()
        var builder = AnnotatedString.Builder()
        for (token in tokens) {
            val style = spanStyle(token.kind, darkTheme)
            var cursor = token.start
            while (cursor < token.end) {
                val nl = source.indexOf('\n', cursor)
                if (nl >= 0 && nl < token.end) {
                    if (cursor < nl) {
                        val segment = source.substring(cursor, nl)
                        if (style != null) builder.pushStyle(style)
                        builder.append(segment)
                        if (style != null) builder.pop()
                    }
                    lines.add(builder.toAnnotatedString())
                    builder = AnnotatedString.Builder()
                    cursor = nl + 1
                } else {
                    val segment = source.substring(cursor, token.end)
                    if (style != null) builder.pushStyle(style)
                    builder.append(segment)
                    if (style != null) builder.pop()
                    break
                }
            }
        }
        lines.add(builder.toAnnotatedString())
        return lines
    }

    private fun spanStyle(kind: TokenKind, dark: Boolean): SpanStyle? = when (kind) {
        TokenKind.Plain -> null
        TokenKind.Keyword -> SpanStyle(
            color = if (dark) Color(0xFFC48FFA) else Color(0xFF9429AB),
            fontWeight = FontWeight.SemiBold,
        )
        TokenKind.Type -> SpanStyle(color = if (dark) Color(0xFF73C7F5) else Color(0xFF0D6E94))
        TokenKind.StringLiteral -> SpanStyle(color = if (dark) Color(0xFF8AD991) else Color(0xFF1C7D38))
        TokenKind.Comment -> SpanStyle(color = if (dark) Color(0xFF949E8F) else Color(0xFF697363))
        TokenKind.Number -> SpanStyle(color = if (dark) Color(0xFFF2B06B) else Color(0xFFB85C0A))
        TokenKind.Decorator -> SpanStyle(color = if (dark) Color(0xFFF0CC73) else Color(0xFF9C660D))
        TokenKind.Function -> SpanStyle(color = if (dark) Color(0xFF8CB5FF) else Color(0xFF2459C7))
    }

    private fun advanceToLineEnd(s: String, start: Int): Int {
        var i = start
        while (i < s.length && s[i] != '\n') i++
        return i
    }

    private fun advanceBlockComment(s: String, start: Int): Int {
        var i = start
        while (i < s.length) {
            if (s[i] == '*' && i + 1 < s.length && s[i + 1] == '/') return i + 2
            i++
        }
        return s.length
    }

    private fun scanPythonPrefixedString(s: String, start: Int): Int? {
        var i = start
        var count = 0
        while (i < s.length && count < 2 && s[i] in "rRfFbBuU") {
            i++
            count++
        }
        if (count == 0 || i >= s.length) return null
        val quote = s[i]
        if (quote != '"' && quote != '\'') return null
        return scanTripleQuote(s, i, quote) ?: advanceQuoted(s, i, quote, allowMultiline = false)
    }

    private fun scanTripleQuote(s: String, start: Int, quote: Char): Int? {
        if (start + 2 >= s.length || s[start + 1] != quote || s[start + 2] != quote) return null
        var i = start + 3
        while (i < s.length) {
            if (s[i] == '\\') {
                i += 2
                continue
            }
            if (s[i] == quote && i + 2 < s.length && s[i + 1] == quote && s[i + 2] == quote) {
                return i + 3
            }
            i++
        }
        return s.length
    }

    private fun advanceQuoted(s: String, start: Int, quote: Char, allowMultiline: Boolean): Int {
        var i = start + 1
        while (i < s.length) {
            val c = s[i]
            if (c == '\\') {
                i += 2
                continue
            }
            if (c == quote) return i + 1
            if (!allowMultiline && c == '\n') return i
            i++
        }
        return s.length
    }

    private fun nextNonSpace(s: String, start: Int): Char? {
        var i = start
        while (i < s.length && (s[i] == ' ' || s[i] == '\t')) i++
        return if (i < s.length) s[i] else null
    }

    private fun isIdentStart(c: Char): Boolean = c == '_' || c == '$' || (c in 'a'..'z') || (c in 'A'..'Z')
    private fun isIdentPart(c: Char): Boolean = isIdentStart(c) || (c in '0'..'9')

    private val PYTHON_KEYWORDS = setOf(
        "False", "None", "True", "and", "as", "assert", "async", "await", "break",
        "case", "class", "continue", "def", "del", "elif", "else", "except", "finally",
        "for", "from", "global", "if", "import", "in", "is", "lambda", "match",
        "nonlocal", "not", "or", "pass", "raise", "return", "try", "while", "with", "yield",
    )

    private val PYTHON_TYPES = setOf(
        "int", "float", "str", "bool", "bytes", "list", "dict", "set", "tuple", "object",
        "Any", "Optional", "Union", "List", "Dict", "Set", "Tuple", "Callable", "Iterable",
        "Sequence", "Mapping", "Literal", "Final", "TypedDict", "Protocol", "Self", "Exception",
    )

    private val JS_KEYWORDS = setOf(
        "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger",
        "default", "delete", "do", "else", "export", "extends", "false", "finally", "for",
        "from", "function", "get", "if", "import", "in", "instanceof", "let", "new", "null",
        "of", "return", "set", "static", "super", "switch", "this", "throw", "true", "try",
        "typeof", "undefined", "var", "void", "while", "with", "yield",
    )

    private val TS_KEYWORDS = JS_KEYWORDS + setOf(
        "abstract", "as", "asserts", "declare", "enum", "implements", "infer", "interface",
        "is", "keyof", "module", "namespace", "override", "private", "protected", "public",
        "readonly", "satisfies", "type",
    )

    private val JS_TYPES = setOf(
        "Array", "BigInt", "Boolean", "Date", "Error", "Function", "JSON", "Map", "Math",
        "Number", "Object", "Promise", "RegExp", "Set", "String", "Symbol", "WeakMap", "WeakSet",
        "Uint8Array", "URL", "Response", "Request", "console", "window", "document",
    )

    private val TS_TYPES = JS_TYPES + setOf(
        "any", "boolean", "never", "number", "object", "string", "symbol", "unknown",
        "Partial", "Required", "Readonly", "Record", "Pick", "Omit", "Exclude", "Extract",
        "NonNullable", "ReturnType", "Parameters", "Awaited",
    )
}
