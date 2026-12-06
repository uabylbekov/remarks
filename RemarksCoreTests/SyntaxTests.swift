import Testing
import Foundation
@testable import RemarksCore

/// Ported from the highlighter spike's lab cases (specs/spikes/02-highlighter-spike.md).
struct SyntaxCase: Sendable, CustomTestStringConvertible {
    let language: String
    let name: String
    let source: String
    let expects: [(SyntaxScope, String)]
    let rejects: [(SyntaxScope, String)]

    var testDescription: String { "\(language): \(name)" }

    init(_ language: String, _ name: String, _ source: String,
         expects: [(SyntaxScope, String)] = [], rejects: [(SyntaxScope, String)] = []) {
        self.language = language
        self.name = name
        self.source = source
        self.expects = expects
        self.rejects = rejects
    }
}

struct SyntaxTests {
    static let cases: [SyntaxCase] = [
        SyntaxCase("swift", "keyword inside string and comment",
                   #"let x = "if \(a) // not a comment" // real"#,
                   expects: [(.keyword, "let"), (.string, #""if \(a) // not a comment""#), (.comment, "// real")],
                   rejects: [(.keyword, "if")]),
        SyntaxCase("swift", "multi-line block comment",
                   "/* a\n func b */ let c = 1",
                   expects: [(.comment, "/* a\n func b */"), (.keyword, "let"), (.number, "1")],
                   rejects: [(.keyword, "func")]),
        SyntaxCase("swift", "multi-line string",
                   "let s = \"\"\"\nline \"quoted\" if\n\"\"\"\nlet t = 2",
                   expects: [(.string, "\"\"\"\nline \"quoted\" if\n\"\"\""), (.number, "2")],
                   rejects: [(.keyword, "if")]),
        SyntaxCase("swift", "unterminated string does not run past the line",
                   "let s = \"abc\nlet t = 1",
                   expects: [(.keyword, "let"), (.number, "1")]),
        SyntaxCase("swift", "emoji and accents keep UTF-16 ranges correct",
                   "let s = \"héllo 😀\" // ok",
                   expects: [(.string, "\"héllo 😀\""), (.comment, "// ok")]),
        SyntaxCase("swift", "attribute, type and call",
                   "@MainActor func run() { Task { await go() } }",
                   expects: [(.attribute, "@MainActor"), (.keyword, "func"), (.function, "run"), (.type, "Task"), (.keyword, "await"), (.function, "go")]),
        SyntaxCase("python", "comment marker inside f-string, then real comment",
                   "s = f\"{x} # not\"  # real",
                   expects: [(.string, "f\"{x} # not\""), (.comment, "# real")]),
        SyntaxCase("python", "triple-quoted docstring with quotes",
                   "def f():\n    \"\"\"doc 'x' if\n    more\"\"\"\n    return 1",
                   expects: [(.keyword, "def"), (.function, "f"), (.string, "\"\"\"doc 'x' if\n    more\"\"\""), (.keyword, "return")],
                   rejects: [(.keyword, "if")]),
        SyntaxCase("python", "decorator and constants",
                   "@dataclass\nclass A:\n    x = None",
                   expects: [(.attribute, "@dataclass"), (.keyword, "class"), (.type, "A"), (.constant, "None")]),
        SyntaxCase("javascript", "template literal with expression",
                   "const t = `a ${b} c`; // done",
                   expects: [(.keyword, "const"), (.string, "`a ${b} c`"), (.comment, "// done")]),
        SyntaxCase("javascript", "TypeScript keywords",
                   "interface User { name: string }\nexport type Id = number",
                   expects: [(.keyword, "interface"), (.type, "User"), (.keyword, "export"), (.keyword, "type")]),
        SyntaxCase("json", "keys versus values",
                   #"{"name": "x", "n": -1.5e3, "ok": true, "z": null}"#,
                   expects: [(.property, "\"name\""), (.string, "\"x\""), (.number, "-1.5e3"), (.constant, "true"), (.constant, "null")],
                   rejects: [(.string, "\"name\"")]),
        SyntaxCase("bash", "variable, comment, quotes",
                   "echo \"hi $USER\" # c\nif [ -f x ]; then echo 'a b'; fi",
                   expects: [(.function, "echo"), (.string, "\"hi $USER\""), (.comment, "# c"), (.keyword, "if"), (.keyword, "then"), (.string, "'a b'"), (.keyword, "fi")]),
        SyntaxCase("bash", "variable outside quotes",
                   "cd ${HOME}/src && ls $1",
                   expects: [(.function, "cd"), (.variable, "${HOME}"), (.variable, "$1")]),
        SyntaxCase("sql", "case-insensitive keywords and comment",
                   "select name, COUNT(*) from users where id = 1 -- c",
                   expects: [(.keyword, "select"), (.function, "COUNT"), (.keyword, "from"), (.keyword, "where"), (.number, "1"), (.comment, "-- c")]),
        SyntaxCase("sql", "escaped quote in string",
                   "select 'it''s' from t",
                   expects: [(.string, "'it''s'")]),
        SyntaxCase("rust", "macro, lifetime and char",
                   "fn main() { let c = 'x'; println!(\"{}\", c); } // end",
                   expects: [(.keyword, "fn"), (.function, "main"), (.string, "'x'"), (.function, "println!"), (.comment, "// end")]),
        SyntaxCase("go", "raw string and defer",
                   "func main() {\n\tdefer f()\n\ts := `a\nb`\n}",
                   expects: [(.keyword, "func"), (.keyword, "defer"), (.string, "`a\nb`")]),
        SyntaxCase("c", "preprocessor and types",
                   "#include <stdio.h>\nint main(void) { return 0; }",
                   expects: [(.attribute, "#include"), (.keyword, "int"), (.function, "main"), (.keyword, "return"), (.number, "0")]),
        SyntaxCase("html", "tags, attributes, values and entities",
                   #"<div class="box" id='a'>Don't <b>bold</b> &amp; more</div>"#,
                   expects: [(.keyword, "div"), (.attribute, "class"), (.string, "\"box\""), (.attribute, "id"), (.string, "'a'"),
                             (.keyword, "b"), (.constant, "&amp;")],
                   rejects: [(.string, "'t <b>bold</b> &amp; more</div>")]),
        SyntaxCase("html", "doctype and a comment that holds a tag",
                   "<!DOCTYPE html>\n<!-- <p>note</p> -->\n<p>hi</p>",
                   expects: [(.attribute, "<!DOCTYPE html>"), (.comment, "<!-- <p>note</p> -->")],
                   rejects: [(.keyword, "html")]),
        SyntaxCase("html", "a closing tag and a multi-line attribute value",
                   "<a href=\"x\n y\">link</a>",
                   expects: [(.keyword, "a"), (.attribute, "href"), (.string, "\"x\n y\"")]),
        SyntaxCase("css", "class, property, hex color, unit and comment",
                   ".card { color: #ff0000; margin: 4px 0; /* note */ }",
                   expects: [(.type, ".card"), (.property, "color"), (.number, "#ff0000"), (.property, "margin"), (.number, "4px"),
                             (.number, "0"), (.comment, "/* note */")]),
        SyntaxCase("css", "pseudo-class is not a property, and a file name is not a class",
                   "a:hover { background: url(a.png) }",
                   expects: [(.keyword, "a"), (.attribute, ":hover"), (.property, "background"), (.function, "url")],
                   rejects: [(.property, "a"), (.type, ".png")]),
        SyntaxCase("css", "at-rule, !important and a value keyword",
                   "@media (min-width: 600px) { .x { display: none !important; } }",
                   expects: [(.keyword, "@media"), (.type, ".x"), (.property, "display"), (.constant, "none"), (.keyword, "!important")],
                   rejects: [(.property, "min-width")]),
        SyntaxCase("css", "custom properties and var()",
                   ":root { --main-color: blue; color: var(--main-color); }",
                   expects: [(.attribute, ":root"), (.variable, "--main-color"), (.property, "color"), (.function, "var")]),
        SyntaxCase("css", "a hyphenated property keeps its keyword-looking tail",
                   ".a { margin-left: 2rem; text-align: center }",
                   expects: [(.property, "margin-left"), (.number, "2rem"), (.property, "text-align"), (.constant, "center")],
                   rejects: [(.constant, "left")]),
        SyntaxCase("swift", "a member is a property, a member call is a function, and a label is a variable",
                   "items.count + store.fetch(id: 1)",
                   expects: [(.property, "count"), (.function, "fetch"), (.variable, "id")],
                   rejects: [(.property, "items"), (.property, "fetch")]),
        SyntaxCase("swift", "declared names and closure arguments are variables",
                   "let total = items.map { $0 + 1 }",
                   expects: [(.variable, "total"), (.variable, "$0"), (.property, "map")]),
        SyntaxCase("swift", "get and set are keywords only as accessors",
                   "var x: Int { get { 1 } }\ncache.set(1)",
                   expects: [(.keyword, "get"), (.function, "set")],
                   rejects: [(.keyword, "set")]),
        SyntaxCase("swift", "an implicit member named like a keyword is a property",
                   "let a = Mode.default",
                   expects: [(.property, "default")],
                   rejects: [(.keyword, "default")]),
        SyntaxCase("swift", "declaration modifiers are keywords",
                   "lazy var a = 1\nweak var b: C?\nfinal class D {}",
                   expects: [(.keyword, "lazy"), (.keyword, "weak"), (.keyword, "final")]),
        SyntaxCase("swift", "a name after a range operator is not a member",
                   "for i in 0...count { x.y }\nlet r = 1..<n",
                   expects: [(.property, "y")],
                   rejects: [(.property, "count"), (.property, "n")]),
        SyntaxCase("rust", "a name after a range operator is not a member",
                   "for i in 1..n { a.b } for j in 0..=m {}",
                   expects: [(.property, "b")],
                   rejects: [(.property, "n"), (.property, "m")]),
        SyntaxCase("javascript", "a name after a spread operator is not a member",
                   "f(...args); a.b",
                   expects: [(.property, "b")],
                   rejects: [(.property, "args")]),
        SyntaxCase("swift", "a member at the very start of the text is still a property",
                   ".default",
                   expects: [(.property, "default")]),
        SyntaxCase("swift", "a ternary, a case label and a dictionary subscript are not argument labels",
                   "let v = cond ? a:b\nswitch x {\ncase y:\n    break\n}\nlet d = [key:value]",
                   rejects: [(.variable, "a"), (.variable, "y"), (.variable, "key")]),
        SyntaxCase("swift", "argument labels are variables across lines and after commas",
                   "func f(\n    id: Int,\n    name: String\n) {}\ng(a: 1, b: 2)",
                   expects: [(.variable, "id"), (.variable, "name"), (.variable, "a"), (.variable, "b")]),
        SyntaxCase("javascript", "a ternary is not an object key",
                   "const v = cond ? a:b;",
                   rejects: [(.property, "a")]),
        SyntaxCase("javascript", "object keys and interface members are properties",
                   "const o = {\n  alpha: 1,\n  beta: 2\n};\ninterface U {\n  name: string;\n  age: number\n}",
                   expects: [(.property, "alpha"), (.property, "beta"), (.property, "name"), (.property, "age")]),
        SyntaxCase("bash", "a comparison is not an assignment",
                   "[ a==b ]\nNAME=1\nls --color=auto",
                   expects: [(.variable, "NAME"), (.attribute, "--color")],
                   rejects: [(.variable, "a")]),
        SyntaxCase("go", "a conversion or constructor call before a parenthesis is a function",
                   "d := Duration(5)",
                   expects: [(.variable, "d"), (.function, "Duration")],
                   rejects: [(.type, "Duration")]),
        SyntaxCase("javascript", "keywords are not keywords as members",
                   "obj.default.class; x.in",
                   expects: [(.property, "default"), (.property, "class"), (.property, "in")],
                   rejects: [(.keyword, "default"), (.keyword, "class"), (.keyword, "in")]),
        SyntaxCase("rust", "keywords are not keywords as members",
                   "a.type; b.match",
                   expects: [(.property, "type"), (.property, "match")],
                   rejects: [(.keyword, "type"), (.keyword, "match")]),
        SyntaxCase("python", "keywords are not keywords as members",
                   "x.is_ok; y.class_",
                   expects: [(.property, "is_ok"), (.property, "class_")]),
        SyntaxCase("sql", "a keyword-named column after a dot is a column, not a keyword",
                   "SELECT t.select, t.from FROM t",
                   expects: [(.property, "select"), (.property, "from")],
                   rejects: [(.keyword, "select")]),
        SyntaxCase("python", "self, attributes, keyword arguments and constants",
                   "self.name = make(key=1)\nMAX_SIZE = 10",
                   expects: [(.variable, "self"), (.property, "name"), (.function, "make"), (.variable, "key"), (.constant, "MAX_SIZE")],
                   rejects: [(.variable, "name")]),
        SyntaxCase("javascript", "declared names, object keys, members and constants",
                   "const total = { count: 1 }; item.price; MAX_RETRIES",
                   expects: [(.variable, "total"), (.property, "count"), (.property, "price"), (.constant, "MAX_RETRIES")]),
        SyntaxCase("go", "exported calls are functions, short declarations are variables and builtin types are types",
                   "x := fmt.Println(1)\nvar n int",
                   expects: [(.variable, "x"), (.function, "Println"), (.type, "int")],
                   rejects: [(.type, "Println")]),
        SyntaxCase("rust", "primitive types, lifetimes, bindings and members",
                   "fn f<'a>(s: &'a str) { let mut v: Vec<u8> = a.b; }",
                   expects: [(.attribute, "'a"), (.type, "str"), (.variable, "v"), (.type, "u8"), (.property, "b")]),
        SyntaxCase("swift", "property accessors are keywords, while member calls named get or set stay properties",
                   "var x: Int { get { 1 } willSet { } }\ncache.get { 1 }; obj.set { 2 }",
                   expects: [(.keyword, "get"), (.keyword, "willSet"), (.property, "get"), (.property, "set")],
                   rejects: [(.keyword, "set")]),
        SyntaxCase("c", "include paths, _t types, dot and arrow members, macro constants and variadic packs",
                   "#include <stdio.h>\n#include<stdbool.h>\nsize_t n = p->len + s.field; int m = MAX_LEN;\ntemplate<typename...args>",
                   expects: [(.string, "<stdio.h>"), (.string, "<stdbool.h>"), (.type, "size_t"), (.property, "len"), (.property, "field"), (.constant, "MAX_LEN")],
                   rejects: [(.property, "args")]),
        SyntaxCase("sql", "columns, parameters and data types",
                   "SELECT u.name FROM users u WHERE id = :id AND age::int > $1;\nCREATE TABLE t (id INTEGER, name VARCHAR(20))",
                   expects: [(.property, "name"), (.variable, ":id"), (.variable, "$1"), (.type, "INTEGER"), (.type, "VARCHAR")],
                   rejects: [(.variable, ":int")]),
        SyntaxCase("bash", "assignments, options and declarations",
                   "NAME=1 ls -la --color\ndeclare -r x",
                   expects: [(.variable, "NAME"), (.attribute, "-la"), (.attribute, "--color"), (.keyword, "declare")]),
    ]

    private func tokens(_ language: String, _ source: String) throws -> [(SyntaxScope, String)] {
        let engine = try #require(SyntaxGrammars.engine(forLanguage: language))
        let text = source as NSString
        return engine.tokens(in: source).map { ($0.scope, text.substring(with: $0.range)) }
    }

    @Test(arguments: cases)
    func highlightsAsExpected(_ testCase: SyntaxCase) throws {
        let found = try tokens(testCase.language, testCase.source)
        for (scope, text) in testCase.expects {
            #expect(found.contains { $0.0 == scope && $0.1 == text }, "missing \(scope) \(text.debugDescription)")
        }
        for (scope, text) in testCase.rejects {
            #expect(!found.contains { $0.0 == scope && $0.1 == text }, "unwanted \(scope) \(text.debugDescription)")
        }
    }

    // Regex cannot do these. They are documented limits, so the expectation is a known issue.

    @Test func nestedBlockCommentsAreAKnownLimit() throws {
        let found = try tokens("swift", "/* a /* b */ c */ let d")
        withKnownIssue("Regex cannot count nested comment depth") {
            #expect(found.contains { $0.0 == .comment && $0.1 == "/* a /* b */ c */" })
        }
    }

    @Test func interpolationContainingQuotesIsAKnownLimit() throws {
        let found = try tokens("swift", #"let s = "a \("b") c""#)
        withKnownIssue("Regex cannot parse nested string literals") {
            #expect(found.contains { $0.0 == .string && $0.1 == #""a \("b") c""# })
        }
    }

    @Test func javascriptRegexLiteralsAreAKnownLimit() throws {
        let found = try tokens("javascript", "const r = /ab+c\"d/g;")
        withKnownIssue("A slash is ambiguous with division without parsing context") {
            #expect(found.contains { $0.0 == .string && $0.1 == "/ab+c\"d/g" })
        }
    }

    // MARK: Engine

    @Test func everyBuiltInGrammarCompiles() {
        for grammar in SyntaxGrammars.all {
            #expect(SyntaxEngine(grammar) != nil, "\(grammar.name) failed to compile")
        }
    }

    @Test func aliasesResolveCaseInsensitively() {
        #expect(SyntaxGrammars.engine(forLanguage: "Swift") != nil)
        #expect(SyntaxGrammars.engine(forLanguage: "PY") != nil)
        #expect(SyntaxGrammars.engine(forLanguage: "ts") != nil)
        #expect(SyntaxGrammars.engine(forLanguage: "klingon") == nil)
    }

    @Test func rangeLimitsTokensToThatRange() throws {
        let engine = try #require(SyntaxGrammars.engine(forLanguage: "swift"))
        let source = "let a = 1\nlet b = 2"
        let second = NSRange(location: 10, length: 9)
        let found = engine.tokens(in: source, range: second)
        #expect(found.allSatisfy { NSLocationInRange($0.range.location, second) })
        #expect(found.contains { $0.scope == .number })
    }
}

struct CodeBlockScannerTests {
    @Test func findsABlockAndItsLanguage() {
        let text = "intro\n```Swift\nlet x = 1\n```\nafter"
        let blocks = CodeBlockScanner.scan(text)
        #expect(blocks.count == 1)
        #expect(blocks.first?.language == "swift")
        let body = blocks.first.map { (text as NSString).substring(with: $0.body) }
        #expect(body == "let x = 1\n")
    }

    @Test func anUnclosedFenceRunsToTheEnd() {
        let text = "```py\nx = 1"
        let blocks = CodeBlockScanner.scan(text)
        #expect(blocks.count == 1)
        #expect(blocks.first?.close == nil)
        #expect(blocks.first?.whole == NSRange(location: 0, length: (text as NSString).length))
    }

    @Test func aFenceWithALanguageDoesNotCloseABlock() {
        let text = "```\ncode\n```js\nmore\n```\n"
        let blocks = CodeBlockScanner.scan(text)
        #expect(blocks.count == 1)
        #expect(blocks.first?.close != nil)
    }

    @Test func aLongerOpenerNeedsAnAtLeastAsLongCloser() {
        let text = "````\n```\ninner\n```\n````\n"
        let blocks = CodeBlockScanner.scan(text)
        #expect(blocks.count == 1)
        let whole = blocks.first.map { (text as NSString).substring(with: $0.whole) }
        #expect(whole == text)
    }

    @Test func findsMultipleBlocksAndIgnoresNoteWithoutFences() {
        #expect(CodeBlockScanner.scan("just text\nmore").isEmpty)
        #expect(CodeBlockScanner.scan("```\na\n```\n\n```\nb\n```").count == 2)
    }

    @Test func emptyDocumentHasNoBlocks() {
        #expect(CodeBlockScanner.scan("").isEmpty)
    }
}
