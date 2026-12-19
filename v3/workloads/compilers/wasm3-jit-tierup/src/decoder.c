#include "wasm_ir.h"
#include "glorp_shim.h"
#include <string.h>

typedef struct {
    const uint8_t *buf;
    uint32_t pos;
    uint32_t end;
} Reader;

static bool rd_u8(Reader *r, uint8_t *out) {
    if (r->pos >= r->end) return false;
    *out = r->buf[r->pos++];
    return true;
}

static bool rd_uleb(Reader *r, uint32_t *out) {
    uint32_t res = 0;
    uint32_t shift = 0;
    for (int i = 0; i < 5; i++) {
        uint8_t b;
        if (!rd_u8(r, &b)) return false;
        res |= (uint32_t)(b & 0x7Fu) << shift;
        if ((b & 0x80u) == 0) {
            *out = res;
            return true;
        }
        shift += 7;
    }
    return false;
}

static bool rd_sleb(Reader *r, int64_t *out) {
    int64_t res = 0;
    uint32_t shift = 0;
    uint8_t b = 0;
    for (int i = 0; i < 10; i++) {
        if (!rd_u8(r, &b)) return false;
        res |= (int64_t)(b & 0x7Fu) << shift;
        shift += 7;
        if ((b & 0x80u) == 0) {
            if (shift < 64 && (b & 0x40u)) {
                res |= (~0LL) << shift;
            }
            *out = res;
            return true;
        }
    }
    return false;
}

static bool rd_const_expr(Reader *r, ConstExpr *ce) {
    memset(ce, 0, sizeof(*ce));
    while (r->pos < r->end && ce->count < 12) {
        uint8_t op;
        if (!rd_u8(r, &op)) return false;
        if (op == OP_END) return true;
        WasmInstr *ins = &ce->ops[ce->count++];
        memset(ins, 0, sizeof(*ins));
        ins->opcode = op;
        ins->branch_hint = HINT_NONE;
        if (op == OP_I32_CONST || op == OP_I64_CONST) {
            if (!rd_sleb(r, &ins->imm0)) return false;
        } else if (op == OP_GLOBAL_GET) {
            uint32_t idx;
            if (!rd_uleb(r, &idx)) return false;
            ins->imm0 = idx;
        } else if (op == OP_I32_ADD || op == OP_I32_SUB || op == OP_I32_MUL) {
            ce->is_extended = 1;
        } else {
            return false;
        }
    }
    return false;
}

static WasmInstr *func_push_ins(WasmFunc *f) {
    if (f->num_ins >= f->cap_ins) {
        uint32_t ncap = f->cap_ins ? f->cap_ins * 2 : 64;
        WasmInstr *ni = (WasmInstr *)glorp_realloc(f->ins, ncap * sizeof(WasmInstr));
        if (!ni) return NULL;
        f->ins = ni;
        f->cap_ins = ncap;
    }
    WasmInstr *ins = &f->ins[f->num_ins++];
    memset(ins, 0, sizeof(*ins));
    ins->branch_hint = HINT_NONE;
    return ins;
}

/* =========================================================================
 * Tail-Call Continuation Bytecode Decoder (Wasm 3.0 return_call / return_call_indirect)
 * ========================================================================= */
typedef struct {
    Reader *r;
    WasmFunc *f;
    RecompileStats *st;
    int32_t depth;
} DecCtx;

typedef bool (*DecHandler)(DecCtx *ctx, uint8_t op);

static bool dec_dispatch(DecCtx *ctx, uint8_t dummy);
static bool dec_simple(DecCtx *ctx, uint8_t op);
static bool dec_block(DecCtx *ctx, uint8_t op);
static bool dec_end(DecCtx *ctx, uint8_t op);
static bool dec_uleb1(DecCtx *ctx, uint8_t op);
static bool dec_call_ind(DecCtx *ctx, uint8_t op);
static bool dec_br_table(DecCtx *ctx, uint8_t op);
static bool dec_mem(DecCtx *ctx, uint8_t op);
static bool dec_sleb1(DecCtx *ctx, uint8_t op);

static const DecHandler g_dec_handlers[8] = {
    dec_simple,   /* 0 */
    dec_block,    /* 1 */
    dec_end,      /* 2 */
    dec_uleb1,    /* 3 */
    dec_call_ind, /* 4 */
    dec_br_table, /* 5 */
    dec_mem,      /* 6 */
    dec_sleb1     /* 7 */
};

static inline uint32_t classify_opcode(uint8_t op) {
    switch (op) {
        case OP_BLOCK:
        case OP_LOOP:
        case OP_IF:
            return 1;
        case OP_END:
            return 2;
        case OP_BR:
        case OP_BR_IF:
        case OP_CALL:
        case OP_RETURN_CALL:
        case OP_LOCAL_GET:
        case OP_LOCAL_SET:
        case OP_LOCAL_TEE:
        case OP_GLOBAL_GET:
        case OP_GLOBAL_SET:
            return 3;
        case OP_CALL_INDIRECT:
        case OP_RETURN_CALL_INDIRECT:
            return 4;
        case OP_BR_TABLE:
            return 5;
        case OP_I32_LOAD:
        case OP_I32_LOAD8_U:
        case OP_I32_STORE:
        case OP_I32_STORE8:
            return 6;
        case OP_I32_CONST:
        case OP_I64_CONST:
            return 7;
        default:
            return 0;
    }
}

static bool dec_dispatch(DecCtx *ctx, uint8_t dummy) {
    (void)dummy;
    if (ctx->r->pos >= ctx->r->end) return ctx->depth == 0;
    uint8_t op = ctx->r->buf[ctx->r->pos++];
    uint32_t cls = classify_opcode(op);
    __attribute__((musttail)) return g_dec_handlers[cls](ctx, op);
}

static bool dec_simple(DecCtx *ctx, uint8_t op) {
    WasmInstr *ins = func_push_ins(ctx->f);
    if (!ins) return false;
    ins->opcode = op;
    ctx->st->insns_decoded++;
    __attribute__((musttail)) return dec_dispatch(ctx, 0);
}

static bool dec_block(DecCtx *ctx, uint8_t op) {
    uint8_t bt;
    if (!rd_u8(ctx->r, &bt)) return false;
    WasmInstr *ins = func_push_ins(ctx->f);
    if (!ins) return false;
    ins->opcode = op;
    ins->imm0 = bt;
    ctx->depth++;
    ctx->st->insns_decoded++;
    __attribute__((musttail)) return dec_dispatch(ctx, 0);
}

static bool dec_end(DecCtx *ctx, uint8_t op) {
    WasmInstr *ins = func_push_ins(ctx->f);
    if (!ins) return false;
    ins->opcode = op;
    ctx->st->insns_decoded++;
    ctx->depth--;
    if (ctx->depth == 0) return true;
    if (ctx->depth < 0) return false;
    __attribute__((musttail)) return dec_dispatch(ctx, 0);
}

static bool dec_uleb1(DecCtx *ctx, uint8_t op) {
    uint32_t v;
    if (!rd_uleb(ctx->r, &v)) return false;
    WasmInstr *ins = func_push_ins(ctx->f);
    if (!ins) return false;
    ins->opcode = op;
    ins->imm0 = (int64_t)v;
    ctx->st->insns_decoded++;
    __attribute__((musttail)) return dec_dispatch(ctx, 0);
}

static bool dec_call_ind(DecCtx *ctx, uint8_t op) {
    uint32_t tidx, tbl;
    if (!rd_uleb(ctx->r, &tidx) || !rd_uleb(ctx->r, &tbl)) return false;
    WasmInstr *ins = func_push_ins(ctx->f);
    if (!ins) return false;
    ins->opcode = op;
    ins->imm0 = (int64_t)tidx;
    ins->imm1 = tbl;
    ctx->st->insns_decoded++;
    __attribute__((musttail)) return dec_dispatch(ctx, 0);
}

static bool dec_br_table(DecCtx *ctx, uint8_t op) {
    uint32_t count;
    if (!rd_uleb(ctx->r, &count) || count > 64) return false;
    uint32_t *targets = (uint32_t *)glorp_malloc((count + 1) * sizeof(uint32_t));
    if (!targets) return false;
    for (uint32_t i = 0; i <= count; i++) {
        if (!rd_uleb(ctx->r, &targets[i])) return false;
    }
    WasmInstr *ins = func_push_ins(ctx->f);
    if (!ins) return false;
    ins->opcode = op;
    ins->imm1 = count;
    ins->br_targets = targets;
    ctx->st->insns_decoded++;
    __attribute__((musttail)) return dec_dispatch(ctx, 0);
}

static bool dec_mem(DecCtx *ctx, uint8_t op) {
    uint32_t align, off;
    if (!rd_uleb(ctx->r, &align) || !rd_uleb(ctx->r, &off)) return false;
    WasmInstr *ins = func_push_ins(ctx->f);
    if (!ins) return false;
    ins->opcode = op;
    ins->imm0 = (int64_t)align;
    ins->imm1 = off;
    ctx->st->insns_decoded++;
    __attribute__((musttail)) return dec_dispatch(ctx, 0);
}

static bool dec_sleb1(DecCtx *ctx, uint8_t op) {
    int64_t v;
    if (!rd_sleb(ctx->r, &v)) return false;
    WasmInstr *ins = func_push_ins(ctx->f);
    if (!ins) return false;
    ins->opcode = op;
    ins->imm0 = v;
    ctx->st->insns_decoded++;
    __attribute__((musttail)) return dec_dispatch(ctx, 0);
}

bool wasm_decode_module(const uint8_t *bytes, uint32_t len, WasmModule *mod, RecompileStats *st) {
    memset(mod, 0, sizeof(*mod));
    if (len < 8) return false;
    if (bytes[0] != 0x00 || bytes[1] != 0x61 || bytes[2] != 0x73 || bytes[3] != 0x6D) return false;
    if (bytes[4] != 0x01 || bytes[5] != 0x00 || bytes[6] != 0x00 || bytes[7] != 0x00) return false;

    Reader r = {bytes, 8, len};
    while (r.pos < r.end) {
        uint8_t sec_id;
        uint32_t sec_len;
        if (!rd_u8(&r, &sec_id) || !rd_uleb(&r, &sec_len)) return false;
        if (r.pos + sec_len > r.end) return false;
        Reader s = {bytes, r.pos, r.pos + sec_len};
        r.pos += sec_len;

        switch (sec_id) {
            case SEC_TYPE: {
                uint32_t n;
                if (!rd_uleb(&s, &n)) return false;
                mod->types = (FuncType *)glorp_calloc(n, sizeof(FuncType));
                mod->num_types = n;
                for (uint32_t i = 0; i < n; i++) {
                    uint8_t tag;
                    uint32_t np, nr;
                    if (!rd_u8(&s, &tag) || tag != 0x60) return false;
                    if (!rd_uleb(&s, &np) || np > 8) return false;
                    mod->types[i].num_params = (uint8_t)np;
                    for (uint32_t j = 0; j < np; j++) {
                        if (!rd_u8(&s, &mod->types[i].params[j])) return false;
                    }
                    if (!rd_uleb(&s, &nr) || nr > 4) return false;
                    mod->types[i].num_results = (uint8_t)nr;
                    for (uint32_t j = 0; j < nr; j++) {
                        if (!rd_u8(&s, &mod->types[i].results[j])) return false;
                    }
                }
                break;
            }
            case SEC_FUNCTION: {
                uint32_t n;
                if (!rd_uleb(&s, &n)) return false;
                mod->funcs = (WasmFunc *)glorp_calloc(n, sizeof(WasmFunc));
                mod->num_funcs = n;
                for (uint32_t i = 0; i < n; i++) {
                    if (!rd_uleb(&s, &mod->funcs[i].type_idx)) return false;
                }
                break;
            }
            case SEC_TABLE: {
                uint32_t n;
                if (!rd_uleb(&s, &n)) return false;
                if (n > 0) {
                    uint8_t et, fl;
                    uint32_t mn, mx = 0;
                    if (!rd_u8(&s, &et) || !rd_u8(&s, &fl) || !rd_uleb(&s, &mn)) return false;
                    if (fl & 1) { if (!rd_uleb(&s, &mx)) return false; }
                    mod->has_table = 1;
                    mod->table_min = mn;
                    mod->table_max = mx;
                }
                break;
            }
            case SEC_MEMORY: {
                uint32_t n;
                if (!rd_uleb(&s, &n)) return false;
                if (n > 0) {
                    uint8_t fl;
                    uint32_t mn, mx = 0;
                    if (!rd_u8(&s, &fl) || !rd_uleb(&s, &mn)) return false;
                    if (fl & 1) { if (!rd_uleb(&s, &mx)) return false; }
                    mod->has_memory = 1;
                    mod->mem_min = mn;
                    mod->mem_max = mx;
                }
                break;
            }
            case SEC_GLOBAL: {
                uint32_t n;
                if (!rd_uleb(&s, &n)) return false;
                mod->globals = (WasmGlobal *)glorp_calloc(n, sizeof(WasmGlobal));
                mod->num_globals = n;
                for (uint32_t i = 0; i < n; i++) {
                    if (!rd_u8(&s, &mod->globals[i].val_type)) return false;
                    if (!rd_u8(&s, &mod->globals[i].is_mut)) return false;
                    if (!rd_const_expr(&s, &mod->globals[i].init)) return false;
                    if (mod->globals[i].init.count == 1 &&
                        mod->globals[i].init.ops[0].opcode == OP_I32_CONST) {
                        mod->globals[i].eval_val = (int32_t)mod->globals[i].init.ops[0].imm0;
                    }
                }
                break;
            }
            case SEC_EXPORT: {
                uint32_t n;
                if (!rd_uleb(&s, &n)) return false;
                mod->exports = (WasmExport *)glorp_calloc(n, sizeof(WasmExport));
                mod->num_exports = n;
                for (uint32_t i = 0; i < n; i++) {
                    uint32_t slen;
                    if (!rd_uleb(&s, &slen) || slen >= 31 || s.pos + slen > s.end) return false;
                    memcpy(mod->exports[i].name, s.buf + s.pos, slen);
                    mod->exports[i].name[slen] = '\0';
                    s.pos += slen;
                    if (!rd_u8(&s, &mod->exports[i].kind)) return false;
                    if (!rd_uleb(&s, &mod->exports[i].index)) return false;
                }
                break;
            }
            case SEC_ELEMENT: {
                uint32_t n;
                if (!rd_uleb(&s, &n)) return false;
                if (n > 0) {
                    uint32_t tidx;
                    ConstExpr off;
                    uint32_t nf;
                    if (!rd_uleb(&s, &tidx) || !rd_const_expr(&s, &off) || !rd_uleb(&s, &nf)) return false;
                    mod->elem_offset = (off.count > 0) ? (uint32_t)off.ops[0].imm0 : 0;
                    mod->elem_funcs = (uint32_t *)glorp_calloc(nf, sizeof(uint32_t));
                    mod->num_elem_funcs = nf;
                    for (uint32_t i = 0; i < nf; i++) {
                        if (!rd_uleb(&s, &mod->elem_funcs[i])) return false;
                    }
                }
                break;
            }
            case SEC_CODE: {
                uint32_t n;
                if (!rd_uleb(&s, &n) || n != mod->num_funcs) return false;
                for (uint32_t i = 0; i < n; i++) {
                    uint32_t blen;
                    if (!rd_uleb(&s, &blen) || s.pos + blen > s.end) return false;
                    Reader body = {bytes, s.pos, s.pos + blen};
                    s.pos += blen;
                    WasmFunc *f = &mod->funcs[i];
                    uint32_t ng;
                    if (!rd_uleb(&body, &ng)) return false;
                    f->num_extra_locals = 0;
                    for (uint32_t g = 0; g < ng; g++) {
                        uint32_t cnt;
                        uint8_t vt;
                        if (!rd_uleb(&body, &cnt) || !rd_u8(&body, &vt)) return false;
                        for (uint32_t k = 0; k < cnt && f->num_extra_locals < 32; k++) {
                            f->local_types[f->num_extra_locals++] = vt;
                        }
                    }
                    DecCtx dctx = {&body, f, st, 1};
                    if (!dec_dispatch(&dctx, 0)) return false;
                    st->funcs_decoded++;
                }
                break;
            }
            case SEC_DATA: {
                uint32_t n;
                if (!rd_uleb(&s, &n)) return false;
                mod->data_segs = (WasmDataSeg *)glorp_calloc(n, sizeof(WasmDataSeg));
                mod->num_data_segs = n;
                for (uint32_t i = 0; i < n; i++) {
                    if (!rd_uleb(&s, &mod->data_segs[i].mem_idx)) return false;
                    if (!rd_const_expr(&s, &mod->data_segs[i].offset)) return false;
                    uint32_t dlen;
                    if (!rd_uleb(&s, &dlen) || s.pos + dlen > s.end) return false;
                    mod->data_segs[i].len = dlen;
                    mod->data_segs[i].bytes = (uint8_t *)glorp_malloc(dlen);
                    memcpy(mod->data_segs[i].bytes, s.buf + s.pos, dlen);
                    s.pos += dlen;
                }
                break;
            }
            default:
                break;
        }
    }
    return true;
}
