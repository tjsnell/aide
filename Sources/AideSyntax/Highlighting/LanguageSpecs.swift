import Foundation
import AideCore

/// Per-language tables for `CodeLexer`.
enum LanguageSpecs {
    private static func words(_ s: String) -> Set<String> {
        Set(s.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
    }

    private static let cComments: [[UInt16]] = [u16("//")]
    private static let cBlock = (open: u16("/*"), close: u16("*/"))
    private static let dq = StringRule("\"")
    private static let sq = StringRule("'")

    // MARK: Swift

    static let swift: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words("""
        associatedtype class deinit enum extension fileprivate func import init inout internal let open \
        operator private precedencegroup protocol public rethrows static struct subscript typealias var \
        break case catch continue default defer do else fallthrough for guard if in repeat return throw \
        switch where while as is super self Self throws try await async actor nonisolated isolated some \
        any consume borrowing consuming copy discard macro package convenience dynamic final indirect lazy \
        mutating nonmutating optional override required unowned weak willSet didSet get set Type Protocol \
        sending each
        """)
        s.constants = words("true false nil")
        s.functionDeclKeywords = ["func"]
        s.typeDeclKeywords = words("class struct enum protocol extension actor typealias associatedtype")
        s.lineComments = cComments
        s.blockComment = cBlock
        s.nestedBlockComments = true
        s.strings = [StringRule("\"\"\"", multiline: true, interpolation: .backslashParen),
                     StringRule("\"", interpolation: .backslashParen)]
        s.hashMode = .swift
        s.atAttributes = true
        s.capitalizedTypes = true
        return s
    }()

    // MARK: Python

    static let python: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words("""
        and as assert async await break class continue def del elif else except finally for from global \
        if import in is lambda nonlocal not or pass raise return try while with yield match case self cls
        """)
        s.constants = words("True False None NotImplemented Ellipsis __name__ __file__")
        s.types = words("int float str bool list dict set tuple bytes bytearray object type frozenset complex range memoryview")
        s.functionDeclKeywords = ["def"]
        s.typeDeclKeywords = ["class"]
        s.lineComments = [u16("#")]
        s.strings = [StringRule("\"\"\"", multiline: true), StringRule("'''", multiline: true), dq, sq]
        s.stringPrefixes = words("r u b f rb br fr rf")
        s.rawPrefixLetters = [UInt16(114)]
        s.atAttributes = true
        s.capitalizedTypes = true
        return s
    }()

    // MARK: JavaScript / TypeScript

    private static let jsKeywords = """
    break case catch class const continue debugger default delete do else export extends finally for \
    function if import in instanceof let new return super switch this throw try typeof var void while \
    with yield async await of static get set from as
    """

    static let javascript: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words(jsKeywords)
        s.constants = words("true false null undefined NaN Infinity")
        s.functionDeclKeywords = ["function"]
        s.typeDeclKeywords = ["class", "extends"]
        s.lineComments = cComments
        s.blockComment = cBlock
        s.strings = [StringRule("`", multiline: true, interpolation: .dollarBrace), dq, sq]
        s.atAttributes = true
        s.regexLiterals = true
        s.capitalizedTypes = true
        s.identExtra = [C.dollar]
        return s
    }()

    static let typescript: CodeSpec = {
        var s = javascript
        s.keywords.formUnion(words("""
        interface type enum implements namespace module declare abstract public private protected readonly \
        keyof infer is asserts unique satisfies override accessor out
        """))
        s.types = words("string number boolean any unknown never void object symbol bigint")
        s.typeDeclKeywords = words("class extends interface type enum implements namespace")
        return s
    }()

    // MARK: C family

    private static let cKeywords = """
    auto break case const continue default do else enum extern for goto if inline register restrict \
    return signed sizeof static struct switch typedef union unsigned volatile while _Alignas _Alignof \
    _Atomic _Bool _Complex _Generic _Noreturn _Static_assert _Thread_local
    """
    private static let cTypes = """
    char short int long float double void bool size_t ssize_t ptrdiff_t intptr_t uintptr_t wchar_t \
    int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t FILE va_list off_t pid_t
    """

    static let c: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words(cKeywords)
        s.types = words(cTypes)
        s.constants = words("NULL true false")
        s.typeDeclKeywords = ["struct", "union", "enum"]
        s.lineComments = cComments
        s.blockComment = cBlock
        s.strings = [dq]
        s.stringPrefixes = words("l u u8")
        s.charLiterals = true
        s.hashMode = .preprocessorAtLineStart
        return s
    }()

    static let cpp: CodeSpec = {
        var s = c
        s.keywords.formUnion(words("""
        alignas alignof and and_eq asm bitand bitor catch class compl concept const_cast consteval constexpr \
        constinit co_await co_return co_yield decltype delete dynamic_cast explicit export friend mutable \
        namespace new noexcept not not_eq operator or or_eq private protected public reinterpret_cast \
        requires static_assert static_cast template this thread_local throw try typeid typename using \
        virtual xor xor_eq override final import module
        """))
        s.types.formUnion(words("char8_t char16_t char32_t string vector map unordered_map set shared_ptr unique_ptr"))
        s.constants.formUnion(["nullptr"])
        s.typeDeclKeywords = words("class struct union enum namespace")
        s.stringPrefixes = words("l u u8 r lr ur u8r")
        s.cppRawStrings = true
        return s
    }()

    static let objc: CodeSpec = {
        var s = c
        s.keywords.formUnion(words("""
        self super in out inout bycopy byref oneway nonatomic atomic strong weak copy assign retain \
        readonly readwrite nullable nonnull __block __weak __strong __unsafe_unretained __kindof
        """))
        s.types.formUnion(words("id instancetype BOOL SEL IMP Class NSInteger NSUInteger CGFloat"))
        s.constants.formUnion(words("YES NO nil Nil"))
        s.objcAt = true
        s.capitalizedTypes = true
        return s
    }()

    // MARK: JVM / .NET

    static let java: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words("""
        abstract assert break case catch class const continue default do else enum extends final finally \
        for goto if implements import instanceof interface native new package private protected public \
        return static strictfp super switch synchronized this throw throws transient try volatile while \
        record sealed permits yield var
        """)
        s.types = words("boolean byte char short int long float double void")
        s.constants = words("true false null")
        s.typeDeclKeywords = words("class interface enum record extends implements")
        s.lineComments = cComments
        s.blockComment = cBlock
        s.strings = [StringRule("\"\"\"", multiline: true), dq]
        s.charLiterals = true
        s.atAttributes = true
        s.capitalizedTypes = true
        return s
    }()

    static let kotlin: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words("""
        as break class continue do else for fun if in interface is object package return super this throw \
        try typealias typeof val var when while by catch constructor delegate dynamic field file finally get \
        import init param property receiver set setparam where actual abstract annotation companion const \
        crossinline data enum expect external final infix inline inner internal lateinit noinline open \
        operator out override private protected public reified sealed suspend tailrec vararg value
        """)
        s.constants = words("true false null")
        s.functionDeclKeywords = ["fun"]
        s.typeDeclKeywords = words("class interface object typealias")
        s.lineComments = cComments
        s.blockComment = cBlock
        s.nestedBlockComments = true
        s.strings = [StringRule("\"\"\"", escapes: false, multiline: true, interpolation: .kotlin),
                     StringRule("\"", interpolation: .kotlin)]
        s.charLiterals = true
        s.atAttributes = true
        s.capitalizedTypes = true
        return s
    }()

    static let csharp: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words("""
        abstract as base break case catch checked class const continue default delegate do else enum event \
        explicit extern finally fixed for foreach goto if implicit in interface internal is lock namespace \
        new operator out override params private protected public readonly ref return sealed sizeof \
        stackalloc static struct switch this throw try typeof unchecked unsafe using virtual volatile while \
        add alias ascending async await by descending equals from get global group into join let nameof on \
        orderby partial record remove select set value when where with yield init required file scoped
        """)
        s.types = words("bool byte char decimal double float int long object sbyte short string uint ulong ushort void dynamic var nint nuint")
        s.constants = words("true false null")
        s.typeDeclKeywords = words("class struct interface enum record namespace")
        s.lineComments = cComments
        s.blockComment = cBlock
        s.strings = [StringRule("\"\"\"", escapes: false, multiline: true), dq]
        s.charLiterals = true
        s.csharpStrings = true
        s.hashMode = .preprocessorAtLineStart
        s.capitalizedTypes = true
        return s
    }()

    // MARK: Go / Rust

    static let go: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words("""
        break case chan const continue default defer else fallthrough for func go goto if import interface \
        map package range return select struct switch type var
        """)
        s.types = words("""
        bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint \
        uint8 uint16 uint32 uint64 uintptr any comparable
        """)
        s.constants = words("true false nil iota")
        s.typeDeclKeywords = ["type"]
        s.lineComments = cComments
        s.blockComment = cBlock
        s.strings = [StringRule("`", escapes: false, multiline: true), dq]
        s.charLiterals = true
        return s
    }()

    static let rust: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words("""
        as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod \
        move mut pub ref return self Self static struct super trait type unsafe use where while union \
        macro_rules yield box
        """)
        s.types = words("i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str")
        s.constants = words("true false")
        s.functionDeclKeywords = ["fn"]
        s.typeDeclKeywords = words("struct enum trait type union impl")
        s.lineComments = cComments
        s.blockComment = cBlock
        s.nestedBlockComments = true
        s.strings = [StringRule("\"", multiline: true)]
        s.rust = true
        s.hashMode = .rustAttribute
        s.capitalizedTypes = true
        return s
    }()

    // MARK: Scripting

    static let ruby: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words("""
        BEGIN END alias and begin break case class def defined? do else elsif end ensure for if in module \
        next not or redo rescue retry return self super then undef unless until when while yield __FILE__ \
        __LINE__ __method__ require require_relative include extend prepend attr_accessor attr_reader \
        attr_writer private protected public raise lambda proc loop
        """)
        s.constants = words("true false nil")
        s.functionDeclKeywords = ["def"]
        s.typeDeclKeywords = ["class", "module"]
        s.lineComments = [u16("#")]
        s.rubyBlockComments = true
        s.strings = [StringRule("\"", multiline: true, interpolation: .hashBrace),
                     StringRule("'", multiline: true),
                     StringRule("`", multiline: true, interpolation: .hashBrace)]
        s.ruby = true
        s.regexLiterals = true
        s.capitalizedTypes = true
        return s
    }()

    static let php: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words("""
        abstract and array as break callable case catch class clone const continue declare default do echo \
        else elseif empty enddeclare endfor endforeach endif endswitch endwhile enum eval exit extends final \
        finally fn for foreach function global goto if implements include include_once instanceof insteadof \
        interface isset list match namespace new or print private protected public readonly require \
        require_once return static switch throw trait try unset use var while xor yield
        """)
        s.types = words("int float string bool object mixed void never iterable self parent")
        s.constants = words("true false null")
        s.caseInsensitive = true
        s.functionDeclKeywords = ["function", "fn"]
        s.typeDeclKeywords = words("class interface trait enum extends implements")
        s.lineComments = [u16("//"), u16("#")]
        s.blockComment = cBlock
        s.strings = [StringRule("\"", multiline: true), StringRule("'", multiline: true)]
        s.dollarVariables = true
        s.phpTags = true
        s.atAttributes = false
        s.capitalizedTypes = true
        return s
    }()

    // MARK: SQL

    static let sql: CodeSpec = {
        var s = CodeSpec()
        s.keywords = words("""
        select from where and or not insert into values update set delete create table drop alter add \
        column index view primary key foreign references join inner left right outer full cross on as \
        group by order having limit offset union all distinct case when then else end is like in between \
        exists default constraint unique check if begin commit rollback transaction with returning asc desc \
        database schema grant revoke trigger function procedure return returns language declare replace \
        cascade truncate natural using over partition window rows range current row preceding following \
        unbounded ilike similar materialized sequence extension type enum to do nothing conflict explain \
        analyze vacuum temporary temp recursive lateral fetch first next only except intersect collate \
        rename owner execute for each before after instead of
        """)
        s.types = words("""
        int integer bigint smallint tinyint serial bigserial decimal numeric real float double precision \
        varchar char character text boolean bool date time timestamp timestamptz interval uuid json jsonb \
        bytea blob clob varying money xml inet cidr
        """)
        s.constants = words("null true false")
        s.caseInsensitive = true
        s.lineComments = [u16("--")]
        s.blockComment = cBlock
        s.strings = [StringRule("'", escapes: false, multiline: true, doubledCloseEscapes: true),
                     StringRule("\"", escapes: false, doubledCloseEscapes: true, kind: .variable),
                     StringRule("`", escapes: false, kind: .variable)]
        s.allCapsConstants = false
        return s
    }()
}
