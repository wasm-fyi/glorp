module types;

extern(C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
}

struct Span {
    uint off;
    uint len;
}

enum TokKind : ubyte {
    Eof = 0,
    Ident,
    Number,
    QuotedLit,
    HeredocStart,
    LBrace,
    RBrace,
    LBracket,
    RBracket,
    LParen,
    RParen,
    Comma,
    Dot,
    DotStar,
    Ellipsis,
    Colon,
    Question,
    Assign,
    FatArrow,
    Eq,
    Neq,
    Lt,
    Le,
    Gt,
    Ge,
    Plus,
    Minus,
    Star,
    Slash,
    Percent,
    AndAnd,
    OrOr,
    Bang,
    Newline,
    // Template tokens emitted inside strings/heredocs
    TplOpen,    // ${ or ${~
    TplDirOpen, // %{ or %{~
    TplClose,   // } or ~}
    TplLit,     // literal segment inside template
    TplEnd,     // end of template
    KwTrue,
    KwFalse,
    KwNull,
    KwFor,
    KwIn,
    KwIf,
    KwElse,
    KwEndif,
    KwEndfor,
}

struct Token {
    TokKind kind;
    ubyte flags; // bit 0: strip_left/indented heredoc, bit 1: strip_right
    uint off;
    uint len;
    uint line;
    double numVal;
}

enum ExprKind : ubyte {
    Null = 0,
    Bool,
    Number,
    String,
    VarRef,
    AttrAccess,
    IndexAccess,
    AttrSplat,
    FullSplat,
    Unary,
    Binary,
    Cond,
    FuncCall,
    Tuple,
    Object,
    ForTuple,
    ForObject,
    Template,
    TplIf,
    TplFor,
}

enum OpCode : byte {
    None = 0,
    Neg = -1,
    Not = -2,
    Add = 1,
    Sub = 2,
    Mul = 3,
    Div = 4,
    Mod = 5,
    Eq = 6,
    Neq = 7,
    Lt = 8,
    Le = 9,
    Gt = 10,
    Ge = 11,
    And = 12,
    Or = 13,
}

struct ObjEntry {
    int keyExpr;
    Span keyLit; // if non-empty and keyExpr < 0
    int valExpr;
}

struct ExprNode {
    ExprKind kind;
    OpCode op;
    ubyte flags; // e.g. for object grouping `...`, bool val, or ellipsis arg
    uint line;
    double numVal;
    Span strSpan;
    int left;     // target / cond / base
    int right;    // index / trueExpr / rhs
    int third;    // falseExpr / keyExpr (for ForObject)
    int fourth;   // filterExpr (for ForExpr)
    int listStart;
    int listCount;
    Span keyVar;  // for `for k, v`
    Span valVar;  // for `for k, v` / `TplFor`
}

struct AttrNode {
    Span name;
    int exprIdx;
    uint line;
}

struct BlockNode {
    Span blockType;
    Span[3] labels;
    ubyte labelCount;
    int attrStart;
    int attrCount;
    int childStart;
    int childCount;
    uint line;
}

enum ValKind : ubyte {
    Null = 0,
    Bool,
    Number,
    String,
    Tuple,
    Object,
}

struct HclVal {
    ValKind kind;
    bool bVal;
    double nVal;
    Span sVal;
    int listStart; // index into valItems or valPairs
    int listCount;
}

struct ValPair {
    Span key;
    int valIdx;
}

enum uint MAX_TOKENS     = 16384;
enum uint MAX_EXPRS      = 8192;
enum uint MAX_LIST_ITEMS = 8192;
enum uint MAX_OBJ_PAIRS  = 4096;
enum uint MAX_ATTRS      = 2048;
enum uint MAX_BLOCKS     = 512;
enum uint MAX_VALS       = 8192;
enum uint MAX_VAL_ITEMS  = 8192;
enum uint MAX_VAL_PAIRS  = 4096;
enum uint STR_POOL_CAP   = 131072;

struct HclArena {
    const(char)* src;
    uint srcLen;

    char* pool;
    uint poolLen;

    Token* tokens;
    uint tokCount;

    ExprNode* exprs;
    int exprCount;

    int* listItems;
    int listCount;

    ObjEntry* objEntries;
    int objCount;

    AttrNode* attrs;
    int attrCount;

    BlockNode* blocks;
    int blockCount;

    HclVal* vals;
    int valCount;

    int* valItems;
    int valItemCount;

    ValPair* valPairs;
    int valPairCount;
}

__gshared HclArena* gHcl = null;

void hclArenaInit(const(char)* src, uint len) @nogc nothrow {
    glorp_heap_reset();
    gHcl = cast(HclArena*)glorp_calloc(1, HclArena.sizeof);
    gHcl.src = src;
    gHcl.srcLen = len;
    gHcl.pool = cast(char*)glorp_malloc(STR_POOL_CAP);
    gHcl.tokens = cast(Token*)glorp_malloc(MAX_TOKENS * Token.sizeof);
    gHcl.exprs = cast(ExprNode*)glorp_malloc(MAX_EXPRS * ExprNode.sizeof);
    gHcl.listItems = cast(int*)glorp_malloc(MAX_LIST_ITEMS * int.sizeof);
    gHcl.objEntries = cast(ObjEntry*)glorp_malloc(MAX_OBJ_PAIRS * ObjEntry.sizeof);
    gHcl.attrs = cast(AttrNode*)glorp_malloc(MAX_ATTRS * AttrNode.sizeof);
    gHcl.blocks = cast(BlockNode*)glorp_malloc(MAX_BLOCKS * BlockNode.sizeof);
    gHcl.vals = cast(HclVal*)glorp_malloc(MAX_VALS * HclVal.sizeof);
    gHcl.valItems = cast(int*)glorp_malloc(MAX_VAL_ITEMS * int.sizeof);
    gHcl.valPairs = cast(ValPair*)glorp_malloc(MAX_VAL_PAIRS * ValPair.sizeof);
}

Span poolIntern(const(char)* s, uint len) @nogc nothrow {
    if (len == 0 || gHcl.poolLen + len > STR_POOL_CAP) {
        return Span(0, 0);
    }
    uint off = gHcl.poolLen;
    memcpy(gHcl.pool + off, s, len);
    gHcl.poolLen += len;
    return Span(off, len);
}

bool spanEqLit(Span sp, const(char)* lit, uint litLen) @nogc nothrow {
    if (sp.len != litLen) return false;
    const(char)* p = gHcl.pool + sp.off;
    for (uint i = 0; i < litLen; i++) {
        if (p[i] != lit[i]) return false;
    }
    return true;
}

bool spanEq(Span a, Span b) @nogc nothrow {
    if (a.len != b.len) return false;
    const(char)* pa = gHcl.pool + a.off;
    const(char)* pb = gHcl.pool + b.off;
    for (uint i = 0; i < a.len; i++) {
        if (pa[i] != pb[i]) return false;
    }
    return true;
}

uint cstrLen(const(char)* s) @nogc nothrow {
    uint n = 0;
    while (s[n] != 0) n++;
    return n;
}

bool spanEqCStr(Span a, const(char)* s) @nogc nothrow {
    return spanEqLit(a, s, cstrLen(s));
}
