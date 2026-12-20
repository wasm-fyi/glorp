module ir;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

enum uint MAX_VARS = 256;
enum uint MAX_PARAMS = 4;
enum uint MAX_CAPTURES = 32;
enum uint MAX_EXPRS = 2048;
enum uint MAX_CEXPRS = 2048;
enum uint MAX_FUNCS = 128;
enum uint MAX_LIST_ITEMS = 4096;

enum PrimOp : ubyte {
    Add = 0,
    Sub = 1,
    Mul = 2,
    Eq  = 3,
    Lt  = 4,
}

enum ExprKind : ubyte {
    Lit = 0,
    Var = 1,
    Prim = 2,
    If = 3,
    Tuple = 4,
    Proj = 5,
    Let = 6,
    Lam = 7,
    App = 8,
    LetRec = 9, // single or pair of mutually recursive closures
}

struct Expr {
    ExprKind kind;
    PrimOp op;
    ubyte arity;     // Lam params, App args, Tuple len, LetRec count (1 or 2)
    uint var_id;     // Var id, Let var, Proj index, LetRec var0
    uint var_id2;    // LetRec var1
    long imm;        // Lit value
    int a;           // child 0 (cond, lhs, fn, val, body)
    int b;           // child 1 (then, rhs, body, rhs2)
    int c;           // child 2 (else, rec_body)
    uint list_off;   // offset into g_id_pool / g_arg_pool
}

// Closed flat-closure target IR (all lambdas lifted to top-level LiftedFunc)
enum CExprKind : ubyte {
    Lit = 0,
    Param = 1,       // index in current function's parameters
    EnvLoad = 2,     // index in current closure's flat environment tuple
    Local = 3,       // let-bound or letrec-bound local variable id
    Prim = 4,
    If = 5,
    Tuple = 6,
    Proj = 7,
    Let = 8,
    MakeClosure = 9, // fn_id + list of captured value CExprs
    CallClosure = 10,// callee CExpr + list of arg CExprs
    LetRecClos = 11, // allocates 1 or 2 recursive closures & patches their self/mutual env slots
}

struct CExpr {
    CExprKind kind;
    PrimOp op;
    ubyte arity;     // Param/EnvLoad/Proj idx, Call arg count, MakeClosure cap count, Tuple len, LetRec count
    uint id;         // fn_id for MakeClosure, local var_id for Local/Let/LetRec
    uint id2;        // second var_id for mutual LetRecClos
    long imm;
    int a;
    int b;
    int c;
    uint list_off;   // offset into g_carg_pool
    uint list_off2;  // second capture list for LetRecClos
    ubyte arity2;    // second capture count for LetRecClos
    uint fn_id2;     // second fn_id for LetRecClos
}

struct LiftedFunc {
    uint id;
    ubyte arity;
    ubyte num_captures;
    int body;        // CExpr index
    bool is_closed;
}

struct IRPool {
    Expr[MAX_EXPRS] exprs;
    uint num_exprs;
    uint[MAX_LIST_ITEMS] id_pool;
    uint num_ids;
    int[MAX_LIST_ITEMS] arg_pool;
    uint num_args;

    CExpr[MAX_CEXPRS] cexprs;
    uint num_cexprs;
    int[MAX_LIST_ITEMS] carg_pool;
    uint num_cargs;
    LiftedFunc[MAX_FUNCS] funcs;
    uint num_funcs;
}

__gshared IRPool g_pool;

void ir_reset() {
    g_pool.num_exprs = 0;
    g_pool.num_ids = 0;
    g_pool.num_args = 0;
    g_pool.num_cexprs = 0;
    g_pool.num_cargs = 0;
    g_pool.num_funcs = 0;
}

int mk_lit(long v) {
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.Lit, PrimOp.Add, 0, 0, 0, v, -1, -1, -1, 0);
    return idx;
}

int mk_var(uint v) {
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.Var, PrimOp.Add, 0, v, 0, 0, -1, -1, -1, 0);
    return idx;
}

int mk_prim(PrimOp op, int lhs, int rhs) {
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.Prim, op, 0, 0, 0, 0, lhs, rhs, -1, 0);
    return idx;
}

int mk_if(int cond, int t, int e) {
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.If, PrimOp.Add, 0, 0, 0, 0, cond, t, e, 0);
    return idx;
}

int mk_tuple(const(int)* items, ubyte n) {
    uint off = g_pool.num_args;
    for (ubyte i = 0; i < n; i++) g_pool.arg_pool[g_pool.num_args++] = items[i];
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.Tuple, PrimOp.Add, n, 0, 0, 0, -1, -1, -1, off);
    return idx;
}

int mk_proj(int tup, uint field_idx) {
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.Proj, PrimOp.Add, 0, field_idx, 0, 0, tup, -1, -1, 0);
    return idx;
}

int mk_let(uint v, int val, int body) {
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.Let, PrimOp.Add, 0, v, 0, 0, val, body, -1, 0);
    return idx;
}

int mk_lam(const(uint)* params, ubyte arity, int body) {
    uint off = g_pool.num_ids;
    for (ubyte i = 0; i < arity; i++) g_pool.id_pool[g_pool.num_ids++] = params[i];
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.Lam, PrimOp.Add, arity, 0, 0, 0, body, -1, -1, off);
    return idx;
}

int mk_app(int fn_e, const(int)* args, ubyte n) {
    uint off = g_pool.num_args;
    for (ubyte i = 0; i < n; i++) g_pool.arg_pool[g_pool.num_args++] = args[i];
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.App, PrimOp.Add, n, 0, 0, 0, fn_e, -1, -1, off);
    return idx;
}

int mk_letrec1(uint fvar, int lam0, int body) {
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.LetRec, PrimOp.Add, 1, fvar, 0, 0, lam0, -1, body, 0);
    return idx;
}

int mk_letrec2(uint fvar0, int lam0, uint fvar1, int lam1, int body) {
    int idx = cast(int)g_pool.num_exprs++;
    g_pool.exprs[idx] = Expr(ExprKind.LetRec, PrimOp.Add, 2, fvar0, fvar1, 0, lam0, lam1, body, 0);
    return idx;
}
