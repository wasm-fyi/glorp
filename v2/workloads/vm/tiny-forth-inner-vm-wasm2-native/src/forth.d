module forth;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    auto d = cast(ubyte*)dst;
    auto s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int val, size_t n) {
    auto d = cast(ubyte*)dst;
    ubyte b = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = b;
    return dst;
}

enum uint MEM_CELLS   = 16384;
enum uint STACK_CELLS = 256;
enum uint OUT_MAX     = 512;

enum uint FLAG_IMMEDIATE = 0x80;
enum uint FLAG_HIDDEN    = 0x40;
enum uint LEN_MASK       = 0x3F;

enum CW : int {
    DOCOL = 1,
    DOVAR,
    DOCON,
    EXIT,
    LIT,
    BRANCH,
    ZBRANCH,
    DO,
    LOOP,
    PLOOP,
    I,
    J,
    LEAVE,
    UNLOOP,
    DUP,
    DROP,
    SWAP,
    OVER,
    ROT,
    NROT,
    TWODUP,
    TOR,
    RFROM,
    RFETCH,
    ADD,
    SUB,
    MUL,
    DIV,
    MOD,
    NEGATE,
    ONE_PLUS,
    ONE_MINUS,
    EQ,
    LT,
    GT,
    ZEQ,
    ZLT,
    AND,
    OR,
    XOR,
    INVERT,
    FETCH,
    STORE,
    PLUS_STORE,
    HERE_P,
    COMMA,
    ALLOT,
    EMIT,
    EXECUTE,
    COLON,
    SEMI,
    IMMEDIATE,
    IF,
    ELSE,
    THEN,
    BEGIN,
    UNTIL,
    WHILE,
    REPEAT,
    DO_COMP,
    LOOP_COMP,
    PLOOP_COMP,
    VARIABLE,
    CONSTANT,
    RECURSE,
    TICK,
    BYE,
}

struct ForthVM {
    int[MEM_CELLS] mem;
    int[STACK_CELLS] ds;
    int[STACK_CELLS] rs;
    ubyte[OUT_MAX] out_buf;

    uint dsp;
    uint rsp;
    uint out_len;

    uint here;
    uint latest;
    int state; // 0 = interpret, 1 = compile
    uint cur_word_hdr;

    // Explicit inner interpreter registers
    uint ip;
    uint w;
    bool running;
    bool err;

    // Cached xt for compilation helpers
    uint xt_docol;
    uint xt_exit;
    uint xt_lit;
    uint xt_branch;
    uint xt_zbranch;
    uint xt_do;
    uint xt_loop;
    uint xt_ploop;
    uint xt_leave;
}

__gshared ForthVM g_vm;

private ubyte upcase(ubyte c) {
    if (c >= 'a' && c <= 'z') return cast(ubyte)(c - ('a' - 'A'));
    return c;
}

private void dpush(int v) {
    if (g_vm.dsp >= STACK_CELLS) {
        g_vm.err = true;
        g_vm.running = false;
        return;
    }
    g_vm.ds[g_vm.dsp++] = v;
}

private int dpop() {
    if (g_vm.dsp == 0) {
        g_vm.err = true;
        g_vm.running = false;
        return 0;
    }
    return g_vm.ds[--g_vm.dsp];
}

private void rpush(int v) {
    if (g_vm.rsp >= STACK_CELLS) {
        g_vm.err = true;
        g_vm.running = false;
        return;
    }
    g_vm.rs[g_vm.rsp++] = v;
}

private int rpop() {
    if (g_vm.rsp == 0) {
        g_vm.err = true;
        g_vm.running = false;
        return 0;
    }
    return g_vm.rs[--g_vm.rsp];
}

private void comma(int cell) {
    if (g_vm.here >= MEM_CELLS) {
        g_vm.err = true;
        g_vm.running = false;
        return;
    }
    g_vm.mem[g_vm.here++] = cell;
}

private uint create_header(const(char)* name, uint len, ubyte flags) {
    uint hdr = g_vm.here;
    comma(cast(int)g_vm.latest);
    comma(cast(int)((flags & (FLAG_IMMEDIATE | FLAG_HIDDEN)) | (len & LEN_MASK)));
    for (uint i = 0; i < len; i++) {
        comma(cast(int)upcase(cast(ubyte)name[i]));
    }
    g_vm.latest = hdr;
    g_vm.cur_word_hdr = hdr;
    return g_vm.here; // Returns CFA address
}

private uint header_cfa(uint hdr) {
    uint len = cast(uint)g_vm.mem[hdr + 1] & LEN_MASK;
    return hdr + 2 + len;
}

private uint add_prim(const(char)[] name, CW cw, bool immediate = false) {
    uint cfa = create_header(name.ptr, cast(uint)name.length, immediate ? cast(ubyte)FLAG_IMMEDIATE : 0);
    comma(cast(int)cw);
    return cfa;
}

private uint find_word(const(char)* name, uint len) {
    uint hdr = g_vm.latest;
    while (hdr != 0) {
        int meta = g_vm.mem[hdr + 1];
        if ((meta & FLAG_HIDDEN) == 0 && (cast(uint)meta & LEN_MASK) == len) {
            bool match = true;
            for (uint i = 0; i < len; i++) {
                if (cast(ubyte)g_vm.mem[hdr + 2 + i] != upcase(cast(ubyte)name[i])) {
                    match = false;
                    break;
                }
            }
            if (match) return hdr;
        }
        hdr = cast(uint)g_vm.mem[hdr];
    }
    return 0;
}

private bool parse_number(const(char)* tok, uint len, int* out_val) {
    if (len == 0) return false;
    uint idx = 0;
    bool neg = false;
    if (tok[0] == '-') {
        if (len == 1) return false;
        neg = true;
        idx = 1;
    } else if (tok[0] == '+') {
        if (len == 1) return false;
        idx = 1;
    }
    int acc = 0;
    for (; idx < len; idx++) {
        ubyte c = cast(ubyte)tok[idx];
        if (c < '0' || c > '9') return false;
        acc = acc * 10 + cast(int)(c - '0');
    }
    *out_val = neg ? -acc : acc;
    return true;
}

struct Scanner {
    const(char)* src;
    uint len;
    uint pos;
}

private bool next_token(Scanner* sc, const(char)** out_ptr, uint* out_len) {
    while (sc.pos < sc.len) {
        ubyte c = cast(ubyte)sc.src[sc.pos];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
            sc.pos++;
            continue;
        }
        if (c == '\\' && (sc.pos + 1 >= sc.len || sc.src[sc.pos + 1] == ' ' || sc.src[sc.pos + 1] == '\t')) {
            while (sc.pos < sc.len && sc.src[sc.pos] != '\n') sc.pos++;
            continue;
        }
        if (c == '(' && (sc.pos + 1 < sc.len && (sc.src[sc.pos + 1] == ' ' || sc.src[sc.pos + 1] == '\t'))) {
            sc.pos += 2;
            while (sc.pos < sc.len && sc.src[sc.pos] != ')') sc.pos++;
            if (sc.pos < sc.len) sc.pos++;
            continue;
        }
        break;
    }
    if (sc.pos >= sc.len) return false;
    uint start = sc.pos;
    while (sc.pos < sc.len) {
        ubyte c = cast(ubyte)sc.src[sc.pos];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') break;
        sc.pos++;
    }
    *out_ptr = sc.src + start;
    *out_len = sc.pos - start;
    return true;
}

// Execute a single codeword dispatch via explicit W register
private void dispatch_word(Scanner* sc) {
    CW cw = cast(CW)g_vm.mem[g_vm.w];
    final switch (cw) {
        case CW.DOCOL:
            rpush(cast(int)g_vm.ip);
            g_vm.ip = g_vm.w + 1;
            break;
        case CW.DOVAR:
            dpush(cast(int)(g_vm.w + 1));
            break;
        case CW.DOCON:
            dpush(g_vm.mem[g_vm.w + 1]);
            break;
        case CW.EXIT:
            g_vm.ip = cast(uint)rpop();
            if (g_vm.ip == 0) g_vm.running = false;
            break;
        case CW.LIT:
            dpush(g_vm.mem[g_vm.ip++]);
            break;
        case CW.BRANCH: {
            int off = g_vm.mem[g_vm.ip];
            g_vm.ip = cast(uint)(cast(int)g_vm.ip + off);
            break;
        }
        case CW.ZBRANCH: {
            int cond = dpop();
            int off = g_vm.mem[g_vm.ip];
            if (cond == 0) {
                g_vm.ip = cast(uint)(cast(int)g_vm.ip + off);
            } else {
                g_vm.ip++;
            }
            break;
        }
        case CW.DO: {
            int start = dpop();
            int limit = dpop();
            rpush(limit);
            rpush(start);
            break;
        }
        case CW.LOOP: {
            int idx = rpop() + 1;
            int limit = g_vm.rs[g_vm.rsp - 1];
            int off = g_vm.mem[g_vm.ip];
            if (idx < limit) {
                rpush(idx);
                g_vm.ip = cast(uint)(cast(int)g_vm.ip + off);
            } else {
                cast(void)rpop(); // drop limit
                g_vm.ip++;
            }
            break;
        }
        case CW.PLOOP: {
            int step = dpop();
            int prev = rpop();
            int idx = prev + step;
            int limit = g_vm.rs[g_vm.rsp - 1];
            int off = g_vm.mem[g_vm.ip];
            bool done = (step >= 0) ? (prev < limit && idx >= limit) : (prev >= limit && idx < limit);
            if (!done) {
                rpush(idx);
                g_vm.ip = cast(uint)(cast(int)g_vm.ip + off);
            } else {
                cast(void)rpop();
                g_vm.ip++;
            }
            break;
        }
        case CW.I:
            dpush(g_vm.rs[g_vm.rsp - 1]);
            break;
        case CW.J:
            dpush(g_vm.rs[g_vm.rsp - 3]);
            break;
        case CW.LEAVE:
            cast(void)rpop();
            cast(void)rpop();
            g_vm.ip = cast(uint)g_vm.mem[g_vm.ip];
            break;
        case CW.UNLOOP:
            cast(void)rpop();
            cast(void)rpop();
            break;
        case CW.DUP: {
            int a = g_vm.ds[g_vm.dsp - 1];
            dpush(a);
            break;
        }
        case CW.DROP:
            cast(void)dpop();
            break;
        case CW.SWAP: {
            int a = g_vm.ds[g_vm.dsp - 1];
            int b = g_vm.ds[g_vm.dsp - 2];
            g_vm.ds[g_vm.dsp - 1] = b;
            g_vm.ds[g_vm.dsp - 2] = a;
            break;
        }
        case CW.OVER: {
            int b = g_vm.ds[g_vm.dsp - 2];
            dpush(b);
            break;
        }
        case CW.ROT: {
            int c = g_vm.ds[g_vm.dsp - 1];
            int b = g_vm.ds[g_vm.dsp - 2];
            int a = g_vm.ds[g_vm.dsp - 3];
            g_vm.ds[g_vm.dsp - 3] = b;
            g_vm.ds[g_vm.dsp - 2] = c;
            g_vm.ds[g_vm.dsp - 1] = a;
            break;
        }
        case CW.NROT: {
            int c = g_vm.ds[g_vm.dsp - 1];
            int b = g_vm.ds[g_vm.dsp - 2];
            int a = g_vm.ds[g_vm.dsp - 3];
            g_vm.ds[g_vm.dsp - 3] = c;
            g_vm.ds[g_vm.dsp - 2] = a;
            g_vm.ds[g_vm.dsp - 1] = b;
            break;
        }
        case CW.TWODUP: {
            int a = g_vm.ds[g_vm.dsp - 1];
            int b = g_vm.ds[g_vm.dsp - 2];
            dpush(b);
            dpush(a);
            break;
        }
        case CW.TOR:
            rpush(dpop());
            break;
        case CW.RFROM:
            dpush(rpop());
            break;
        case CW.RFETCH:
            dpush(g_vm.rs[g_vm.rsp - 1]);
            break;
        case CW.ADD: {
            int b = dpop();
            int a = dpop();
            dpush(a + b);
            break;
        }
        case CW.SUB: {
            int b = dpop();
            int a = dpop();
            dpush(a - b);
            break;
        }
        case CW.MUL: {
            int b = dpop();
            int a = dpop();
            dpush(a * b);
            break;
        }
        case CW.DIV: {
            int b = dpop();
            int a = dpop();
            dpush(b != 0 ? a / b : 0);
            break;
        }
        case CW.MOD: {
            int b = dpop();
            int a = dpop();
            dpush(b != 0 ? a % b : 0);
            break;
        }
        case CW.NEGATE:
            g_vm.ds[g_vm.dsp - 1] = -g_vm.ds[g_vm.dsp - 1];
            break;
        case CW.ONE_PLUS:
            g_vm.ds[g_vm.dsp - 1] += 1;
            break;
        case CW.ONE_MINUS:
            g_vm.ds[g_vm.dsp - 1] -= 1;
            break;
        case CW.EQ: {
            int b = dpop();
            int a = dpop();
            dpush(a == b ? -1 : 0);
            break;
        }
        case CW.LT: {
            int b = dpop();
            int a = dpop();
            dpush(a < b ? -1 : 0);
            break;
        }
        case CW.GT: {
            int b = dpop();
            int a = dpop();
            dpush(a > b ? -1 : 0);
            break;
        }
        case CW.ZEQ: {
            int a = dpop();
            dpush(a == 0 ? -1 : 0);
            break;
        }
        case CW.ZLT: {
            int a = dpop();
            dpush(a < 0 ? -1 : 0);
            break;
        }
        case CW.AND: {
            int b = dpop();
            int a = dpop();
            dpush(a & b);
            break;
        }
        case CW.OR: {
            int b = dpop();
            int a = dpop();
            dpush(a | b);
            break;
        }
        case CW.XOR: {
            int b = dpop();
            int a = dpop();
            dpush(a ^ b);
            break;
        }
        case CW.INVERT:
            g_vm.ds[g_vm.dsp - 1] = ~g_vm.ds[g_vm.dsp - 1];
            break;
        case CW.FETCH: {
            uint addr = cast(uint)dpop();
            dpush(addr < MEM_CELLS ? g_vm.mem[addr] : 0);
            break;
        }
        case CW.STORE: {
            uint addr = cast(uint)dpop();
            int val = dpop();
            if (addr < MEM_CELLS) g_vm.mem[addr] = val;
            break;
        }
        case CW.PLUS_STORE: {
            uint addr = cast(uint)dpop();
            int val = dpop();
            if (addr < MEM_CELLS) g_vm.mem[addr] += val;
            break;
        }
        case CW.HERE_P:
            dpush(cast(int)g_vm.here);
            break;
        case CW.COMMA:
            comma(dpop());
            break;
        case CW.ALLOT: {
            int n = dpop();
            g_vm.here = cast(uint)(cast(int)g_vm.here + n);
            break;
        }
        case CW.EMIT: {
            int ch = dpop();
            if (g_vm.out_len < OUT_MAX) {
                g_vm.out_buf[g_vm.out_len++] = cast(ubyte)(ch & 0xFF);
            }
            break;
        }
        case CW.EXECUTE: {
            uint xt = cast(uint)dpop();
            g_vm.w = xt;
            dispatch_word(sc);
            break;
        }
        case CW.COLON: {
            const(char)* tok = null;
            uint tlen = 0;
            if (!next_token(sc, &tok, &tlen)) {
                g_vm.err = true;
                break;
            }
            cast(void)create_header(tok, tlen, cast(ubyte)FLAG_HIDDEN);
            comma(cast(int)CW.DOCOL);
            g_vm.state = 1;
            break;
        }
        case CW.SEMI:
            comma(cast(int)g_vm.xt_exit);
            g_vm.mem[g_vm.cur_word_hdr + 1] &= ~cast(int)FLAG_HIDDEN;
            g_vm.state = 0;
            break;
        case CW.IMMEDIATE:
            g_vm.mem[g_vm.latest + 1] ^= cast(int)FLAG_IMMEDIATE;
            break;
        case CW.IF:
            comma(cast(int)g_vm.xt_zbranch);
            dpush(cast(int)g_vm.here);
            comma(0);
            break;
        case CW.ELSE: {
            uint patch_if = cast(uint)dpop();
            comma(cast(int)g_vm.xt_branch);
            dpush(cast(int)g_vm.here);
            comma(0);
            g_vm.mem[patch_if] = cast(int)g_vm.here - cast(int)patch_if;
            break;
        }
        case CW.THEN: {
            uint patch = cast(uint)dpop();
            g_vm.mem[patch] = cast(int)g_vm.here - cast(int)patch;
            break;
        }
        case CW.BEGIN:
            dpush(cast(int)g_vm.here);
            break;
        case CW.UNTIL: {
            uint target = cast(uint)dpop();
            comma(cast(int)g_vm.xt_zbranch);
            comma(cast(int)target - cast(int)g_vm.here);
            break;
        }
        case CW.WHILE:
            comma(cast(int)g_vm.xt_zbranch);
            dpush(cast(int)g_vm.here);
            comma(0);
            break;
        case CW.REPEAT: {
            uint while_patch = cast(uint)dpop();
            uint begin_target = cast(uint)dpop();
            comma(cast(int)g_vm.xt_branch);
            comma(cast(int)begin_target - cast(int)g_vm.here);
            g_vm.mem[while_patch] = cast(int)g_vm.here - cast(int)while_patch;
            break;
        }
        case CW.DO_COMP:
            comma(cast(int)g_vm.xt_do);
            dpush(cast(int)g_vm.here);
            break;
        case CW.LOOP_COMP: {
            uint loop_start = cast(uint)dpop();
            comma(cast(int)g_vm.xt_loop);
            comma(cast(int)loop_start - cast(int)g_vm.here);
            break;
        }
        case CW.PLOOP_COMP: {
            uint loop_start = cast(uint)dpop();
            comma(cast(int)g_vm.xt_ploop);
            comma(cast(int)loop_start - cast(int)g_vm.here);
            break;
        }
        case CW.VARIABLE: {
            const(char)* tok = null;
            uint tlen = 0;
            if (!next_token(sc, &tok, &tlen)) {
                g_vm.err = true;
                break;
            }
            cast(void)create_header(tok, tlen, 0);
            comma(cast(int)CW.DOVAR);
            comma(0);
            break;
        }
        case CW.CONSTANT: {
            const(char)* tok = null;
            uint tlen = 0;
            if (!next_token(sc, &tok, &tlen)) {
                g_vm.err = true;
                break;
            }
            cast(void)create_header(tok, tlen, 0);
            comma(cast(int)CW.DOCON);
            comma(dpop());
            break;
        }
        case CW.RECURSE:
            comma(cast(int)header_cfa(g_vm.cur_word_hdr));
            break;
        case CW.TICK: {
            const(char)* tok = null;
            uint tlen = 0;
            if (!next_token(sc, &tok, &tlen)) {
                g_vm.err = true;
                break;
            }
            uint hdr = find_word(tok, tlen);
            if (hdr == 0) {
                g_vm.err = true;
                break;
            }
            uint xt = header_cfa(hdr);
            if (g_vm.state == 1) {
                comma(cast(int)g_vm.xt_lit);
                comma(cast(int)xt);
            } else {
                dpush(cast(int)xt);
            }
            break;
        }
        case CW.BYE:
            g_vm.running = false;
            break;
    }
}

// Explicit IP / W inner interpreter loop (NEXT)
private void run_inner(uint entry_xt, Scanner* sc) {
    g_vm.w = entry_xt;
    g_vm.ip = 0;
    g_vm.running = true;

    dispatch_word(sc);
    while (g_vm.running && g_vm.ip != 0 && !g_vm.err) {
        // NEXT: W = *IP++; execute(W)
        g_vm.w = cast(uint)g_vm.mem[g_vm.ip++];
        dispatch_word(sc);
    }
}

void forth_init() {
    for (uint i = 0; i < MEM_CELLS; i++) g_vm.mem[i] = 0;
    g_vm.dsp = 0;
    g_vm.rsp = 0;
    g_vm.out_len = 0;
    g_vm.here = 1; // cell 0 reserved as null link
    g_vm.latest = 0;
    g_vm.state = 0;
    g_vm.cur_word_hdr = 0;
    g_vm.ip = 0;
    g_vm.w = 0;
    g_vm.running = false;
    g_vm.err = false;

    g_vm.xt_exit    = add_prim("EXIT", CW.EXIT);
    g_vm.xt_lit     = add_prim("LIT", CW.LIT);
    g_vm.xt_branch  = add_prim("BRANCH", CW.BRANCH);
    g_vm.xt_zbranch = add_prim("0BRANCH", CW.ZBRANCH);
    g_vm.xt_do      = add_prim("(DO)", CW.DO);
    g_vm.xt_loop    = add_prim("(LOOP)", CW.LOOP);
    g_vm.xt_ploop   = add_prim("(+LOOP)", CW.PLOOP);
    g_vm.xt_leave   = add_prim("UNLOOP", CW.UNLOOP);

    add_prim("I", CW.I);
    add_prim("J", CW.J);
    add_prim("DUP", CW.DUP);
    add_prim("DROP", CW.DROP);
    add_prim("SWAP", CW.SWAP);
    add_prim("OVER", CW.OVER);
    add_prim("ROT", CW.ROT);
    add_prim("-ROT", CW.NROT);
    add_prim("2DUP", CW.TWODUP);
    add_prim(">R", CW.TOR);
    add_prim("R>", CW.RFROM);
    add_prim("R@", CW.RFETCH);
    add_prim("+", CW.ADD);
    add_prim("-", CW.SUB);
    add_prim("*", CW.MUL);
    add_prim("/", CW.DIV);
    add_prim("MOD", CW.MOD);
    add_prim("NEGATE", CW.NEGATE);
    add_prim("1+", CW.ONE_PLUS);
    add_prim("1-", CW.ONE_MINUS);
    add_prim("=", CW.EQ);
    add_prim("<", CW.LT);
    add_prim(">", CW.GT);
    add_prim("0=", CW.ZEQ);
    add_prim("0<", CW.ZLT);
    add_prim("AND", CW.AND);
    add_prim("OR", CW.OR);
    add_prim("XOR", CW.XOR);
    add_prim("INVERT", CW.INVERT);
    add_prim("@", CW.FETCH);
    add_prim("!", CW.STORE);
    add_prim("+!", CW.PLUS_STORE);
    add_prim("HERE", CW.HERE_P);
    add_prim(",", CW.COMMA);
    add_prim("ALLOT", CW.ALLOT);
    add_prim("EMIT", CW.EMIT);
    add_prim("EXECUTE", CW.EXECUTE);
    add_prim(":", CW.COLON);
    add_prim(";", CW.SEMI, true);
    add_prim("IMMEDIATE", CW.IMMEDIATE, true);
    add_prim("IF", CW.IF, true);
    add_prim("ELSE", CW.ELSE, true);
    add_prim("THEN", CW.THEN, true);
    add_prim("BEGIN", CW.BEGIN, true);
    add_prim("UNTIL", CW.UNTIL, true);
    add_prim("WHILE", CW.WHILE, true);
    add_prim("REPEAT", CW.REPEAT, true);
    add_prim("DO", CW.DO_COMP, true);
    add_prim("LOOP", CW.LOOP_COMP, true);
    add_prim("+LOOP", CW.PLOOP_COMP, true);
    add_prim("VARIABLE", CW.VARIABLE);
    add_prim("CONSTANT", CW.CONSTANT);
    add_prim("RECURSE", CW.RECURSE, true);
    add_prim("'", CW.TICK, true);
    add_prim("BYE", CW.BYE);
}

bool forth_eval(const(char)[] code) {
    Scanner sc;
    sc.src = code.ptr;
    sc.len = cast(uint)code.length;
    sc.pos = 0;

    const(char)* tok = null;
    uint tlen = 0;
    while (!g_vm.err && next_token(&sc, &tok, &tlen)) {
        uint hdr = find_word(tok, tlen);
        if (hdr != 0) {
            bool is_imm = (g_vm.mem[hdr + 1] & FLAG_IMMEDIATE) != 0;
            uint xt = header_cfa(hdr);
            if (g_vm.state == 1 && !is_imm) {
                comma(cast(int)xt);
            } else {
                run_inner(xt, &sc);
            }
        } else {
            int val = 0;
            if (!parse_number(tok, tlen, &val)) {
                g_vm.err = true;
                return false;
            }
            if (g_vm.state == 1) {
                comma(cast(int)g_vm.xt_lit);
                comma(val);
            } else {
                dpush(val);
            }
        }
    }
    return !g_vm.err;
}
