module ir;

const uint MAX_FUNCS = 32;
const uint MAX_STMTS_PER_FUNC = 48;
const uint MAX_REGS = 24;
const uint MAX_FIELDS = 8;

// Taint label bitmask (sources)
const uint TAINT_NONE       = 0;
const uint TAINT_HTTP_PARAM = 1 << 0;
const uint TAINT_CLI_ARG    = 1 << 1;
const uint TAINT_ENV_VAR    = 1 << 2;
const uint TAINT_FILE_READ  = 1 << 3;
const uint TAINT_COOKIE     = 1 << 4;

// Sanitization clearance bits packed in upper half of taint state:
// A taint value carries (source_mask) in bits 0..7 and (cleared_sinks_mask) in bits 8..15.
const uint CLEAR_SQL   = 1 << 8;
const uint CLEAR_SHELL = 1 << 9;
const uint CLEAR_PATH  = 1 << 10;
const uint CLEAR_HTML  = 1 << 11;
const uint CLEAR_ALL   = CLEAR_SQL | CLEAR_SHELL | CLEAR_PATH | CLEAR_HTML;

enum OpKind : char {
    OP_SOURCE,
    OP_COPY,
    OP_COMBINE,
    OP_STORE_FIELD,
    OP_LOAD_FIELD,
    OP_SANITIZE,
    OP_CALL,
    OP_SINK,
    OP_RET,
}

enum SinkKind : char {
    SINK_SQL_EXEC,
    SINK_SHELL_EXEC,
    SINK_PATH_OPEN,
    SINK_HTML_WRITE,
}

struct Stmt {
    OpKind op;
    char dst;
    char src1;
    char src2;
    char arg2;
    char arg3;
    uint mask_or_callee; // taint mask for SOURCE/SANITIZE, callee id for CALL, SinkKind for SINK
    char field_idx;
}

struct FunctionIR {
    uint id;
    uint num_params;
    uint stmt_count;
    bool is_entry;
    Stmt[MAX_STMTS_PER_FUNC] stmts;
}

struct ProgramIR {
    uint func_count;
    FunctionIR[MAX_FUNCS] funcs;
}

fn void zero_bytes(char* dst, uint len) {
    for (uint i = 0; i < len; i++) {
        dst[i] = 0;
    }
}

fn void reset_program(ProgramIR* prog) {
    *prog = {};
}

fn uint add_func(ProgramIR* prog, uint num_params, bool is_entry) {
    uint id = prog.func_count;
    if (id >= MAX_FUNCS) return id - 1;
    prog.funcs[id].id = id;
    prog.funcs[id].num_params = num_params;
    prog.funcs[id].stmt_count = 0;
    prog.funcs[id].is_entry = is_entry;
    prog.func_count++;
    return id;
}

fn void emit(ProgramIR* prog, uint fid, OpKind op, char dst, char s1, char s2, uint extra, char field_idx = 0, char a2 = 0, char a3 = 0) {
    FunctionIR* f = &prog.funcs[fid];
    if (f.stmt_count >= MAX_STMTS_PER_FUNC) return;
    Stmt* st = &f.stmts[f.stmt_count++];
    st.op = op;
    st.dst = dst;
    st.src1 = s1;
    st.src2 = s2;
    st.arg2 = a2;
    st.arg3 = a3;
    st.mask_or_callee = extra;
    st.field_idx = field_idx;
}
