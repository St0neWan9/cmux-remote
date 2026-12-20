package dev.trenta.termremote.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CodeSyntaxHighlighterTest {
    @Test
    fun detectsFormatsForMarkdownPythonJavaScriptAndTypeScript() {
        assertEquals(ProjectFileFormat.Markdown, ProjectFileFormat.detectPath("README.md"))
        assertEquals(ProjectFileFormat.Python, ProjectFileFormat.detectPath("scripts/run.py"))
        assertEquals(ProjectFileFormat.JavaScript, ProjectFileFormat.detectPath("web/app.jsx"))
        assertEquals(ProjectFileFormat.TypeScript, ProjectFileFormat.detectPath("web/page.tsx"))
        assertEquals(ProjectFileFormat.Plain, ProjectFileFormat.detectPath("Makefile"))
    }

    @Test
    fun tokenizesPythonAndTypeScriptLosslessly() {
        val py = "@staticmethod\ndef calc(x: int) -> str:\n    # note\n    return f\"{x}\""
        val pyTokens = CodeSyntaxHighlighter.tokenize(py, ProjectFileFormat.Python)
        assertEquals(py, pyTokens.joinToString("") { py.substring(it.start, it.end) })
        assertTrue(pyTokens.any { it.kind == CodeSyntaxHighlighter.TokenKind.Decorator && py.substring(it.start, it.end) == "@staticmethod" })
        assertTrue(pyTokens.any { it.kind == CodeSyntaxHighlighter.TokenKind.Keyword && py.substring(it.start, it.end) == "def" })
        assertTrue(pyTokens.any { it.kind == CodeSyntaxHighlighter.TokenKind.Type && py.substring(it.start, it.end) == "int" })
        assertTrue(pyTokens.any { it.kind == CodeSyntaxHighlighter.TokenKind.Comment && py.substring(it.start, it.end) == "# note" })

        val ts = "export interface Item { readonly count: number; } // ok\nconst label = `n=1`;"
        val tsTokens = CodeSyntaxHighlighter.tokenize(ts, ProjectFileFormat.TypeScript)
        assertEquals(ts, tsTokens.joinToString("") { ts.substring(it.start, it.end) })
        assertTrue(tsTokens.any { it.kind == CodeSyntaxHighlighter.TokenKind.Keyword && ts.substring(it.start, it.end) == "interface" })
        assertTrue(tsTokens.any { it.kind == CodeSyntaxHighlighter.TokenKind.Type && ts.substring(it.start, it.end) == "number" })
        assertTrue(tsTokens.any { it.kind == CodeSyntaxHighlighter.TokenKind.StringLiteral && ts.substring(it.start, it.end) == "`n=1`" })
    }

    @Test
    fun highlightLinesPreservesMultilineTokensAcrossLineBreaks() {
        val py = "x = \"\"\"line1\nline2\"\"\"\ndef ok():\n    pass"
        val lines = CodeSyntaxHighlighter.highlightLines(py, ProjectFileFormat.Python, darkTheme = false, highlighted = true)
        assertEquals(4, lines.size)
        assertEquals("x = \"\"\"line1", lines[0].text)
        assertEquals("line2\"\"\"", lines[1].text)
        assertTrue(lines[1].spanStyles.isNotEmpty())
        assertTrue(lines[2].spanStyles.isNotEmpty())

        val plain = CodeSyntaxHighlighter.highlightLines("a\n\nb", ProjectFileFormat.Plain, darkTheme = false, highlighted = false)
        assertEquals(listOf("a", "", "b"), plain.map { it.text })
    }
}
