import Foundation

/// Starter grammars (Spike 02). Swift values for now, but `Codable` data, so they could move to bundled files.
public enum SyntaxGrammars {
    private static let tripleDouble = "\"\"\""

    private static func rule(_ scope: SyntaxScope, _ pattern: String) -> SyntaxRule {
        SyntaxRule(scope: scope, pattern: pattern)
    }

    private static func words(_ list: String) -> String {
        #"(?<!\.)\b(?:"# + list.split(separator: " ").joined(separator: "|") + #")\b"#
    }

    private static let cStyleComments = [
        rule(.comment, #"//[^\n]*"#),
        rule(.comment, #"/\*[\s\S]*?\*/"#),
    ]

    private static let doubleQuoted = #""(?:\\.|[^"\\\n])*""#
    private static let singleQuoted = #"'(?:\\.|[^'\\\n])*'"#
    private static let number = #"\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?)\b"#
    private static let call = #"\b[a-z_][A-Za-z0-9_]*(?=\()"#
    private static let capitalized = #"\b[A-Z][A-Za-z0-9_]*\b"#
    /// A name after a single `.` is a member. Not after `..` or `...` (ranges and spreads). List it after calls and types so
    /// `.run(` stays a function and `.Foo` a type.
    private static let member = #"(?<=[^.]\.|^\.)[A-Za-z_]\w*"#
    /// SCREAMING_SNAKE_CASE names are constants by convention (the underscore keeps `URL` and `JSON` as types).
    private static let screamingConstant = #"\b[A-Z][A-Z0-9]*_[A-Z0-9_]*\b"#
    /// An argument label: a name directly before `:` that follows `(` or `,`. This keeps `case x:`, a ternary `a ? b:c` and a
    /// dictionary subscript `[k:v]` from being read as labels.
    private static let argumentLabel = #"(?<=[(,]\s{0,24})[A-Za-z_]\w*(?=:(?![:=]))"#
    /// An object key or interface member: a name directly before `:` that opens an object, follows `,` or `;`, or starts a line.
    private static let objectKey = #"(?<=[({,;]\s{0,24}|(?m:^)[ \t]{0,24})[A-Za-z_$][\w$]*(?=:(?![:=]))"#

    public static let all: [SyntaxGrammar] = [swift, python, javascript, json, bash, sql, rust, go, c, html, css]

    /// Compiled engines keyed by every alias. Compiling the combined regex is the expensive part, so do it once.
    private static let enginesByAlias: [String: SyntaxEngine] = {
        var map: [String: SyntaxEngine] = [:]
        for grammar in all {
            guard let engine = SyntaxEngine(grammar) else { continue }
            for alias in grammar.aliases { map[alias] = engine }
        }
        return map
    }()

    /// The engine for a fence language such as "swift" or "py". Nil if the language is unknown.
    public static func engine(forLanguage language: String) -> SyntaxEngine? {
        enginesByAlias[language.lowercased()]
    }

    public static let swift = SyntaxGrammar(name: "Swift", aliases: ["swift"], ignoresCase: false, rules: cStyleComments + [
        rule(.string, tripleDouble + #"[\s\S]*?"# + tripleDouble),
        rule(.string, doubleQuoted),
        rule(.attribute, #"[@#][A-Za-z_]\w*"#),
        rule(.number, number),
        rule(.keyword, words("func let var struct class enum protocol extension if else guard switch case default for while repeat return break continue import in is as try await async throws rethrows throw defer do catch init deinit self Self super static private public internal fileprivate package open final override where associatedtype typealias subscript some any actor nonisolated mutating nonmutating inout lazy weak unowned convenience required indirect dynamic fallthrough operator prefix postfix infix precedencegroup macro consuming borrowing")),
        rule(.keyword, #"(?<!\.)\b(?:get|set|willSet|didSet)\b(?=\s*\{)"#),
        rule(.constant, words("true false nil")),
        rule(.variable, #"\$\d+"#),
        rule(.function, call),
        rule(.type, capitalized),
        rule(.property, member),
        rule(.variable, argumentLabel),
        rule(.variable, #"(?<=\b(?:let|var) )[A-Za-z_]\w*"#),
    ])

    public static let python = SyntaxGrammar(name: "Python", aliases: ["python", "py"], ignoresCase: false, rules: [
        rule(.comment, #"#[^\n]*"#),
        rule(.string, #"[rRbBfFuU]{0,2}(?:"# + tripleDouble + #"[\s\S]*?"# + tripleDouble + #"|'''[\s\S]*?''')"#),
        rule(.string, #"[rRbBfFuU]{0,2}(?:"# + doubleQuoted + "|" + singleQuoted + ")"),
        rule(.attribute, #"@[A-Za-z_][\w.]*"#),
        rule(.number, number),
        rule(.keyword, words("def class if elif else for while return import from as with try except finally raise pass break continue lambda yield global nonlocal assert del in is not and or async await match case")),
        rule(.constant, words("True False None")),
        rule(.constant, screamingConstant),
        rule(.variable, words("self cls")),
        rule(.function, call),
        rule(.type, capitalized),
        rule(.property, member),
        rule(.variable, #"\b[a-z_]\w*(?=\s*=(?!=))"#),
    ])

    public static let javascript = SyntaxGrammar(name: "JavaScript/TypeScript", aliases: ["javascript", "js", "typescript", "ts", "jsx", "tsx"], ignoresCase: false, rules: cStyleComments + [
        rule(.string, #"`(?:\\.|[^`\\])*`"#),
        rule(.string, doubleQuoted),
        rule(.string, singleQuoted),
        rule(.attribute, #"@[A-Za-z_]\w*"#),
        rule(.number, number),
        rule(.keyword, words("function const let var if else for while do return import export from as default class extends new this super typeof instanceof in of try catch finally throw switch case break continue async await yield static get set interface type enum implements public private protected readonly declare namespace")),
        rule(.constant, words("true false null undefined NaN Infinity")),
        rule(.constant, screamingConstant),
        rule(.function, call),
        rule(.type, capitalized),
        rule(.property, member),
        rule(.property, objectKey),
        rule(.variable, #"(?<=\b(?:const|let|var) )[A-Za-z_$][\w$]*"#),
    ])

    public static let json = SyntaxGrammar(name: "JSON", aliases: ["json", "jsonc"], ignoresCase: false, rules: cStyleComments + [
        rule(.property, doubleQuoted + #"(?=\s*:)"#),
        rule(.string, doubleQuoted),
        rule(.number, #"-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#),
        rule(.constant, words("true false null")),
    ])

    public static let bash = SyntaxGrammar(name: "Shell", aliases: ["bash", "sh", "shell", "zsh"], ignoresCase: false, rules: [
        rule(.comment, #"(?:^|(?<=\s))#[^\n]*"#),
        rule(.string, #"'[^']*'"#),
        rule(.string, #""(?:\\.|[^"\\])*""#),
        rule(.variable, #"\$(?:\{[^}\n]*\}|[A-Za-z_]\w*|[0-9@#?$!*-])"#),
        rule(.number, #"\b\d+\b"#),
        rule(.keyword, words("if then else elif fi for while until do done case esac in function select return exit export local readonly unset source alias declare typeset eval exec trap shift break continue")),
        rule(.function, words("echo cd ls cat grep sed awk find mkdir rm cp mv git curl chmod chown sudo xargs sort uniq head tail printf read test touch tee tr cut wc diff tar zip unzip ssh scp rsync wget kill ps env pwd open brew npm yarn pip python python3 node make docker swift xcodebuild which basename dirname")),
        rule(.attribute, #"(?<=\s)--?[A-Za-z][\w-]*"#),
        rule(.variable, #"(?<![\w.-])[A-Za-z_]\w*(?==(?!=))"#),
    ])

    public static let sql = SyntaxGrammar(name: "SQL", aliases: ["sql", "sqlite", "postgres", "mysql"], ignoresCase: true, rules: [
        rule(.comment, #"--[^\n]*"#),
        rule(.comment, #"/\*[\s\S]*?\*/"#),
        rule(.string, #"'(?:''|[^'])*'"#),
        rule(.number, #"\b\d+(?:\.\d+)?\b"#),
        rule(.string, #""[^"\n]*""#),
        rule(.keyword, words("select from where and or not in is null like between join inner outer left right full cross natural on using group by order having limit offset insert into values update set delete create table view trigger drop alter add column index primary key foreign references unique default check constraint cascade as distinct union intersect except all case when then else end exists asc desc with returning begin commit rollback transaction truncate replace explain analyze over partition")),
        rule(.constant, words("true false")),
        rule(.type, words("int integer bigint smallint tinyint varchar char boolean decimal numeric timestamp serial uuid jsonb blob real float double")),
        rule(.variable, #"(?<![:\w]):[A-Za-z_]\w*|\$\d+"#),
        rule(.function, #"\b[A-Za-z_]\w*(?=\()"#),
        rule(.property, member),
    ])

    public static let rust = SyntaxGrammar(name: "Rust", aliases: ["rust", "rs"], ignoresCase: false, rules: cStyleComments + [
        rule(.string, #""(?:\\.|[^"\\])*""#),
        rule(.string, #"'(?:\\(?:x[0-9a-fA-F]{2}|u\{[0-9a-fA-F]+\}|.)|[^'\\\n])'"#),
        rule(.attribute, #"#!?\[[^\]\n]*\]"#),
        rule(.attribute, #"'[A-Za-z_]\w*\b(?!')"#),
        rule(.number, number),
        rule(.keyword, words("fn let mut const static struct enum union impl trait pub use mod crate self Self super if else match for while loop return break continue as in ref move async await dyn where type unsafe extern macro_rules")),
        rule(.constant, words("true false None Some Ok Err")),
        rule(.constant, screamingConstant),
        rule(.type, #"\b(?:[iu](?:8|16|32|64|128|size)|f32|f64|bool|char|str)\b"#),
        rule(.function, #"\b[a-z_][A-Za-z0-9_]*!?(?=\()"#),
        rule(.type, capitalized),
        rule(.property, member),
        rule(.variable, #"(?<=\blet |\blet mut )[A-Za-z_]\w*"#),
    ])

    public static let go = SyntaxGrammar(name: "Go", aliases: ["go", "golang"], ignoresCase: false, rules: cStyleComments + [
        rule(.string, #"`[^`]*`"#),
        rule(.string, doubleQuoted),
        rule(.string, #"'(?:\\(?:x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4}|U[0-9a-fA-F]{8}|[0-7]{3}|.)|[^'\\\n])'"#),
        rule(.number, number),
        rule(.keyword, words("func var const type struct interface map chan package import if else for range switch case default return break continue go defer select fallthrough goto")),
        rule(.constant, words("true false nil iota")),
        rule(.constant, screamingConstant),
        rule(.type, words("string int int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 uintptr float32 float64 complex64 complex128 bool byte rune error any")),
        // Exported functions are capitalized in Go, so any name before `(` is a call.
        rule(.function, #"\b[A-Za-z_]\w*(?=\()"#),
        rule(.type, capitalized),
        rule(.property, member),
        rule(.variable, #"\b[A-Za-z_]\w*(?=\s*:=)|(?<=\bvar )[A-Za-z_]\w*"#),
    ])

    public static let c = SyntaxGrammar(name: "C/C++", aliases: ["c", "cpp", "c++", "h", "objc", "objective-c"], ignoresCase: false, rules: cStyleComments + [
        rule(.string, doubleQuoted),
        rule(.string, #"'(?:\\.|[^'\\\n])+'"#),
        rule(.attribute, #"(?m:^[ \t]*#[ \t]*\w+)"#),
        rule(.string, #"(?<=#include[ \t]{0,8}|#import[ \t]{0,8})<[^>\n]+>"#),
        rule(.number, number),
        rule(.keyword, words("if else for while do switch case default break continue return goto struct union enum typedef static extern const volatile sizeof inline void int char short long float double unsigned signed class public private protected namespace template typename using new delete this virtual override auto bool register restrict constexpr noexcept explicit friend mutable operator decltype try catch throw static_cast dynamic_cast reinterpret_cast const_cast")),
        rule(.constant, words("true false NULL nullptr")),
        rule(.constant, screamingConstant),
        rule(.type, #"\b[a-z_][a-z0-9_]*_t\b"#),
        rule(.function, call),
        rule(.type, capitalized),
        rule(.property, #"(?<=[^.]\.|^\.|->)[A-Za-z_]\w*"#),
    ])

    /// Markup has no state in a flat regex, so each part is found by what surrounds it: a tag name follows `<` or `</`, a
    /// string is the value after `=`, an attribute is a name before `=`. Text content is left alone, and so is what is
    /// inside `<script>` and `<style>`, which stay uncolored.
    public static let html = SyntaxGrammar(name: "HTML", aliases: ["html", "htm", "xhtml", "xml", "svg"], ignoresCase: true, rules: [
        rule(.comment, #"<!--[\s\S]*?-->"#),
        rule(.attribute, #"<![A-Za-z]+[^>\n]*>"#),
        rule(.string, #"(?<==)"[^"]*""#),
        rule(.string, #"(?<==)'[^']*'"#),
        rule(.keyword, #"(?<=<|</)[A-Za-z][\w:-]*"#),
        rule(.attribute, #"[A-Za-z_:@][\w:.-]*(?=\s*=)"#),
        rule(.constant, #"&(?:[A-Za-z]+|#\d+|#x[0-9A-Fa-f]+);"#),
    ])

    /// A declaration's property is the name before a `:` whose value ends in `;` or `}`, which is what tells it from a
    /// pseudo-class such as `a:hover`. Selectors precede `{` on the same line, keeping lookahead bounded in linear time.
    public static let css = SyntaxGrammar(name: "CSS", aliases: ["css"], ignoresCase: true, rules: [
        rule(.comment, #"/\*[\s\S]*?\*/"#),
        rule(.string, doubleQuoted),
        rule(.string, singleQuoted),
        rule(.keyword, #"@[A-Za-z-]+"#),
        rule(.keyword, #"!\s*important"#),
        rule(.variable, #"--[A-Za-z0-9_-]+"#),
        rule(.type, #"[.#][A-Za-z_-][\w-]*(?=[^{};\n]*\{)"#),
        rule(.property, #"(?<![/\w-])[A-Za-z-]+(?=\s*:(?!//)\s*[^;{}\n]*[;}])"#),
        rule(.number, #"#(?:[0-9a-f]{8}|[0-9a-f]{6}|[0-9a-f]{3,4})\b"#),
        rule(.number, #"(?<![\w#.-])-?(?:\d+\.?\d*|\.\d+)(?:px|rem|em|vh|vw|vmin|vmax|ms|s|deg|fr|pt|cm|mm|in|%)?"#),
        rule(.keyword, words("html body div span p a ul ol li h1 h2 h3 h4 h5 h6 img button input section header footer nav main table tr td th form label textarea select svg article aside figure video canvas code pre small strong em") + #"(?=[^{};\n]*\{)"#),
        rule(.attribute, #"::?[A-Za-z-]+(?=[^{};\n]*\{)"#),
        rule(.function, #"[A-Za-z-]+(?=\()"#),
        rule(.constant, #"(?<![\w-])(?:none|auto|inherit|initial|unset|normal|bold|italic|solid|dashed|dotted|block|inline|flex|grid|absolute|relative|fixed|sticky|static|center|left|right|top|bottom|transparent|hidden|visible|nowrap|pointer)(?![\w-])"#),
    ])
}
