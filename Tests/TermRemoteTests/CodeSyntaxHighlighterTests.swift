import Foundation
import Testing
import TermRemoteCore

@Suite struct CodeSyntaxHighlighterTests {
    @Test func detectsSupportedFileFormatsFromPathsAndFenceTags() {
        #expect(ProjectFileFormat.detect(path: "docs/README.md") == .markdown)
        #expect(ProjectFileFormat.detect(path: "notes/guide.MARKDOWN") == .markdown)
        #expect(ProjectFileFormat.detect(path: "scripts/train.py") == .python)
        #expect(ProjectFileFormat.detect(path: "web/app.js") == .javascript)
        #expect(ProjectFileFormat.detect(path: "web/Button.jsx") == .javascript)
        #expect(ProjectFileFormat.detect(path: "web/index.ts") == .typescript)
        #expect(ProjectFileFormat.detect(path: "web/Page.tsx") == .typescript)
        #expect(ProjectFileFormat.detect(path: "config/settings.json") == .plain)

        #expect(ProjectFileFormat.detect(extensionOrLanguage: "python") == .python)
        #expect(ProjectFileFormat.detect(extensionOrLanguage: "javascript") == .javascript)
        #expect(ProjectFileFormat.detect(extensionOrLanguage: "typescript") == .typescript)
    }

    @Test func tokenizesPythonKeywordsDecoratorsStringsCommentsAndTypes() {
        let code = """
        @dataclass
        def greet(name: str, count: int = 2) -> str:
            # Say hello
            return f"hi {name}"
        """
        let tokens = CodeSyntaxHighlighter().tokenize(code, format: .python)
        let rendered = tokens.map { String(code[$0.range]) }.joined()
        #expect(rendered == code)

        let byKind = Dictionary(grouping: tokens, by: \.kind).mapValues { $0.map { String(code[$0.range]) } }
        #expect(byKind[.decorator]?.contains("@dataclass") == true)
        #expect(byKind[.keyword]?.contains("def") == true)
        #expect(byKind[.keyword]?.contains("return") == true)
        #expect(byKind[.type]?.contains("str") == true)
        #expect(byKind[.type]?.contains("int") == true)
        #expect(byKind[.function]?.contains("greet") == true)
        #expect(byKind[.number]?.contains("2") == true)
        #expect(byKind[.comment]?.contains("# Say hello") == true)
        #expect(byKind[.string]?.contains("f\"hi {name}\"") == true)
    }

    @Test func tokenizesTypeScriptAndJavaScriptConstructs() {
        let ts = """
        /* header */
        export interface User { readonly id: number; name: string; }
        const greet = (u: User): Promise<string> => `hello ${u.name}`; // line
        """
        let tokens = CodeSyntaxHighlighter().tokenize(ts, format: .typescript)
        #expect(tokens.map { String(ts[$0.range]) }.joined() == ts)

        let byKind = Dictionary(grouping: tokens, by: \.kind).mapValues { $0.map { String(ts[$0.range]) } }
        #expect(byKind[.comment]?.contains("/* header */") == true)
        #expect(byKind[.comment]?.contains("// line") == true)
        #expect(byKind[.keyword]?.contains("export") == true)
        #expect(byKind[.keyword]?.contains("interface") == true)
        #expect(byKind[.keyword]?.contains("readonly") == true)
        #expect(byKind[.keyword]?.contains("const") == true)
        #expect(byKind[.type]?.contains("number") == true)
        #expect(byKind[.type]?.contains("string") == true)
        #expect(byKind[.type]?.contains("Promise") == true)
        #expect(byKind[.string]?.contains("`hello ${u.name}`") == true)
    }

    @Test func fallsBackToSinglePlainTokenAboveSizeCap() {
        let huge = String(repeating: "const x = 1;\n", count: 20_000)
        let tokens = CodeSyntaxHighlighter().tokenize(huge, format: .javascript)
        #expect(tokens.count == 1)
        #expect(tokens.first?.kind == .plain)
    }
}
