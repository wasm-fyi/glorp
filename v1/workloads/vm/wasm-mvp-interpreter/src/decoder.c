#include "wasm_vm.h"
#include "xxhash.h"
#include <string.h>
#include <stdlib.h>

typedef struct {
    const uint8_t *buf;
    uint32_t len;
    uint32_t pos;
} Reader;

static bool read_u8(Reader *r, uint8_t *out) {
    if (r->pos >= r->len) return false;
    *out = r->buf[r->pos++];
    return true;
}

static bool read_bytes(Reader *r, uint32_t n, const uint8_t **out) {
    if (r->pos + n > r->len || r->pos + n < r->pos) return false;
    *out = r->buf + r->pos;
    r->pos += n;
    return true;
}

static bool read_u32_leb(Reader *r, uint32_t *out) {
    uint32_t res = 0;
    uint32_t shift = 0;
    for (uint32_t i = 0; i < 5; i++) {
        uint8_t b;
        if (!read_u8(r, &b)) return false;
        res |= (uint32_t)(b & 0x7Fu) << shift;
        if ((b & 0x80u) == 0) {
            *out = res;
            return true;
        }
        shift += 7;
    }
    return false;
}

static bool read_i32_leb(Reader *r, int32_t *out) {
    uint32_t res = 0;
    uint32_t shift = 0;
    uint8_t b = 0;
    for (uint32_t i = 0; i < 5; i++) {
        if (!read_u8(r, &b)) return false;
        res |= (uint32_t)(b & 0x7Fu) << shift;
        shift += 7;
        if ((b & 0x80u) == 0) {
            if (shift < 32 && (b & 0x40u)) {
                res |= (~0u) << shift;
            }
            *out = (int32_t)res;
            return true;
        }
    }
    return false;
}

static bool read_i64_leb(Reader *r, int64_t *out) {
    uint64_t res = 0;
    uint32_t shift = 0;
    uint8_t b = 0;
    for (uint32_t i = 0; i < 10; i++) {
        if (!read_u8(r, &b)) return false;
        res |= (uint64_t)(b & 0x7Fu) << shift;
        shift += 7;
        if ((b & 0x80u) == 0) {
            if (shift < 64 && (b & 0x40u)) {
                res |= (~0ULL) << shift;
            }
            *out = (int64_t)res;
            return true;
        }
    }
    return false;
}

static bool is_valid_valtype(uint8_t t) {
    return t == VAL_I32 || t == VAL_I64 || t == VAL_F32 || t == VAL_F64;
}

static bool is_valid_blocktype(uint8_t t) {
    return t == VAL_EMPTY || is_valid_valtype(t);
}

static bool read_limits(Reader *r, uint32_t *out_min, uint32_t *out_max, uint32_t hard_max) {
    uint8_t flags;
    if (!read_u8(r, &flags)) return false;
    if (!read_u32_leb(r, out_min)) return false;
    if (flags == 0) {
        *out_max = hard_max;
    } else if (flags == 1) {
        if (!read_u32_leb(r, out_max)) return false;
        if (*out_max < *out_min) return false;
        if (*out_max > hard_max) *out_max = hard_max;
    } else {
        return false;
    }
    return *out_min <= hard_max;
}

static bool read_init_expr(Reader *r, WasmVal *out) {
    uint8_t op;
    if (!read_u8(r, &op)) return false;
    if (op == 0x41) { // i32.const
        out->type = VAL_I32;
        if (!read_i32_leb(r, &out->u.i32)) return false;
    } else if (op == 0x42) { // i64.const
        out->type = VAL_I64;
        if (!read_i64_leb(r, &out->u.i64)) return false;
    } else if (op == 0x43) { // f32.const
        const uint8_t *p;
        if (!read_bytes(r, 4, &p)) return false;
        out->type = VAL_F32;
        memcpy(&out->u.u32, p, 4);
    } else if (op == 0x44) { // f64.const
        const uint8_t *p;
        if (!read_bytes(r, 8, &p)) return false;
        out->type = VAL_F64;
        memcpy(&out->u.u64, p, 8);
    } else {
        return false;
    }
    uint8_t end_op;
    if (!read_u8(r, &end_op) || end_op != 0x0B) return false;
    return true;
}

typedef struct {
    uint32_t op_pc;
    uint32_t else_pc;
    uint32_t jump_idx;
    uint8_t kind;
    uint8_t block_type;
} ParseBlock;

static JumpEntry g_tmp_jumps[WASM_MAX_JUMPS];

static bool validate_and_index_code(WasmModule *mod, WasmFunc *fn) {
    if (fn->type_idx >= mod->ntypes) return false;
    const FuncType *ft = &mod->types[fn->type_idx];

    JumpEntry *tmp_jumps = g_tmp_jumps;
    uint32_t nj = 0;

    ParseBlock bstack[128];
    uint32_t bsp = 0;

    // Function top-level block
    bstack[bsp].op_pc = 0;
    bstack[bsp].else_pc = 0;
    bstack[bsp].jump_idx = nj;
    bstack[bsp].kind = BLK_FUNC;
    bstack[bsp].block_type = ft->nresults > 0 ? ft->results[0] : VAL_EMPTY;
    tmp_jumps[nj].op_pc = 0;
    tmp_jumps[nj].else_pc = 0;
    tmp_jumps[nj].end_pc = 0;
    tmp_jumps[nj].kind = BLK_FUNC;
    tmp_jumps[nj].result_type = bstack[bsp].block_type;
    tmp_jumps[nj].arity = (uint8_t)ft->nresults;
    nj++;
    bsp++;

    Reader cr = { fn->code, fn->code_len, 0 };
    while (cr.pos < cr.len && bsp > 0) {
        uint32_t pc = cr.pos;
        uint8_t op;
        if (!read_u8(&cr, &op)) return false;

        switch (op) {
            case 0x02: // block
            case 0x03: // loop
            case 0x04: { // if
                uint8_t bt;
                if (!read_u8(&cr, &bt) || !is_valid_blocktype(bt)) return false;
                if (bsp >= 128 || nj >= WASM_MAX_JUMPS) return false;
                uint8_t kind = (op == 0x02) ? BLK_BLOCK : (op == 0x03 ? BLK_LOOP : BLK_IF);
                bstack[bsp].op_pc = pc;
                bstack[bsp].else_pc = 0;
                bstack[bsp].jump_idx = nj;
                bstack[bsp].kind = kind;
                bstack[bsp].block_type = bt;

                tmp_jumps[nj].op_pc = pc;
                tmp_jumps[nj].else_pc = 0;
                tmp_jumps[nj].end_pc = 0;
                tmp_jumps[nj].kind = kind;
                tmp_jumps[nj].result_type = bt;
                tmp_jumps[nj].arity = (bt == VAL_EMPTY) ? 0 : 1;
                nj++;
                bsp++;
                break;
            }
            case 0x05: { // else
                if (bsp == 0 || bstack[bsp - 1].kind != BLK_IF || bstack[bsp - 1].else_pc != 0) {
                    return false;
                }
                bstack[bsp - 1].else_pc = pc;
                tmp_jumps[bstack[bsp - 1].jump_idx].else_pc = pc;
                break;
            }
            case 0x0B: { // end
                if (bsp == 0) return false;
                bsp--;
                tmp_jumps[bstack[bsp].jump_idx].end_pc = pc;
                break;
            }
            case 0x0C: // br
            case 0x0D: { // br_if
                uint32_t depth;
                if (!read_u32_leb(&cr, &depth) || depth >= bsp) return false;
                break;
            }
            case 0x0E: { // br_table
                uint32_t cnt, d;
                if (!read_u32_leb(&cr, &cnt) || cnt > 256) return false;
                for (uint32_t i = 0; i < cnt; i++) {
                    if (!read_u32_leb(&cr, &d) || d >= bsp) return false;
                }
                if (!read_u32_leb(&cr, &d) || d >= bsp) return false;
                break;
            }
            case 0x10: { // call
                uint32_t fidx;
                if (!read_u32_leb(&cr, &fidx) || fidx >= mod->nfuncs) return false;
                break;
            }
            case 0x11: { // call_indirect
                uint32_t tidx;
                uint8_t tbl_idx;
                if (!read_u32_leb(&cr, &tidx) || tidx >= mod->ntypes) return false;
                if (!read_u8(&cr, &tbl_idx) || tbl_idx != 0 || !mod->table.present) return false;
                break;
            }
            case 0x20: // local.get
            case 0x21: // local.set
            case 0x22: { // local.tee
                uint32_t lidx;
                if (!read_u32_leb(&cr, &lidx) || lidx >= ft->nparams + fn->nlocals) return false;
                break;
            }
            case 0x23: // global.get
            case 0x24: { // global.set
                uint32_t gidx;
                if (!read_u32_leb(&cr, &gidx) || gidx >= mod->nglobals) return false;
                break;
            }
            case 0x3F: // memory.size
            case 0x40: { // memory.grow
                uint8_t z;
                if (!read_u8(&cr, &z) || z != 0 || !mod->mem.present) return false;
                break;
            }
            case 0x41: { // i32.const
                int32_t v;
                if (!read_i32_leb(&cr, &v)) return false;
                break;
            }
            case 0x42: { // i64.const
                int64_t v;
                if (!read_i64_leb(&cr, &v)) return false;
                break;
            }
            case 0x43: { // f32.const
                const uint8_t *p;
                if (!read_bytes(&cr, 4, &p)) return false;
                break;
            }
            case 0x44: { // f64.const
                const uint8_t *p;
                if (!read_bytes(&cr, 8, &p)) return false;
                break;
            }
            default:
                if (op >= 0x28 && op <= 0x3E) { // memory load/store: align + offset
                    uint32_t align, offset;
                    if (!mod->mem.present) return false;
                    if (!read_u32_leb(&cr, &align) || !read_u32_leb(&cr, &offset)) return false;
                }
                break;
        }
    }

    if (bsp != 0 || cr.pos != cr.len) return false;

    fn->njumps = nj;
    fn->jumps = (JumpEntry *)glorp_malloc(nj * sizeof(JumpEntry));
    if (!fn->jumps) return false;
    memcpy(fn->jumps, tmp_jumps, nj * sizeof(JumpEntry));
    return true;
}

bool wasm_decode_module(WasmModule *mod, const uint8_t *buf, uint32_t len) {
    memset(mod, 0, sizeof(*mod));
    mod->start_func = -1;
    for (uint32_t i = 0; i < WASM_MAX_TABLE; i++) mod->table.elems[i] = -1;
    mod->section_hash = 14695981039346656037ULL;

    if (len < 8) return false;
    if (buf[0] != 0x00 || buf[1] != 0x61 || buf[2] != 0x73 || buf[3] != 0x6D) return false;
    if (buf[4] != 0x01 || buf[5] != 0x00 || buf[6] != 0x00 || buf[7] != 0x00) return false;

    Reader r = { buf, len, 8 };
    uint32_t code_count = 0;
    uint8_t prev_sec = 0;

    while (r.pos < r.len) {
        uint8_t sec_id;
        uint32_t sec_len;
        const uint8_t *sec_bytes;
        if (!read_u8(&r, &sec_id)) return false;
        if (!read_u32_leb(&r, &sec_len)) return false;
        if (!read_bytes(&r, sec_len, &sec_bytes)) return false;

        if (sec_id != 0) {
            if (sec_id <= prev_sec) return false;
            prev_sec = sec_id;
        }
        mod->section_hash ^= XXH64(sec_bytes, sec_len, (uint64_t)sec_id + 0x9e3779b97f4a7c15ULL);

        Reader sr = { sec_bytes, sec_len, 0 };
        switch (sec_id) {
            case 0: // Custom
                break;
            case 1: { // Type
                uint32_t cnt;
                if (!read_u32_leb(&sr, &cnt) || cnt > WASM_MAX_TYPES) return false;
                mod->ntypes = cnt;
                for (uint32_t i = 0; i < cnt; i++) {
                    uint8_t form;
                    if (!read_u8(&sr, &form) || form != 0x60) return false;
                    uint32_t np, nr;
                    if (!read_u32_leb(&sr, &np) || np > WASM_MAX_PARAMS) return false;
                    mod->types[i].nparams = np;
                    for (uint32_t p = 0; p < np; p++) {
                        if (!read_u8(&sr, &mod->types[i].params[p]) || !is_valid_valtype(mod->types[i].params[p])) return false;
                    }
                    if (!read_u32_leb(&sr, &nr) || nr > 1) return false;
                    mod->types[i].nresults = nr;
                    for (uint32_t k = 0; k < nr; k++) {
                        if (!read_u8(&sr, &mod->types[i].results[k]) || !is_valid_valtype(mod->types[i].results[k])) return false;
                    }
                }
                break;
            }
            case 2: { // Import (MVP zero-import sandbox)
                uint32_t cnt;
                if (!read_u32_leb(&sr, &cnt) || cnt != 0) return false;
                break;
            }
            case 3: { // Function
                uint32_t cnt;
                if (!read_u32_leb(&sr, &cnt) || cnt > WASM_MAX_FUNCS) return false;
                mod->nfuncs = cnt;
                for (uint32_t i = 0; i < cnt; i++) {
                    if (!read_u32_leb(&sr, &mod->funcs[i].type_idx)) return false;
                    if (mod->funcs[i].type_idx >= mod->ntypes) return false;
                }
                break;
            }
            case 4: { // Table
                uint32_t cnt;
                if (!read_u32_leb(&sr, &cnt) || cnt > 1) return false;
                if (cnt == 1) {
                    uint8_t elem_type;
                    if (!read_u8(&sr, &elem_type) || elem_type != 0x70) return false;
                    if (!read_limits(&sr, &mod->table.size, &mod->table.max_size, WASM_MAX_TABLE)) return false;
                    mod->table.present = true;
                }
                break;
            }
            case 5: { // Memory
                uint32_t cnt;
                if (!read_u32_leb(&sr, &cnt) || cnt > 1) return false;
                if (cnt == 1) {
                    if (!read_limits(&sr, &mod->mem.pages, &mod->mem.max_pages, 16)) return false;
                    mod->mem.byte_len = mod->mem.pages * WASM_PAGE_SIZE;
                    if (mod->mem.byte_len > 0) {
                        mod->mem.data = (uint8_t *)glorp_calloc(mod->mem.byte_len, 1);
                        if (!mod->mem.data) return false;
                    }
                    mod->mem.present = true;
                }
                break;
            }
            case 6: { // Global
                uint32_t cnt;
                if (!read_u32_leb(&sr, &cnt) || cnt > WASM_MAX_GLOBALS) return false;
                mod->nglobals = cnt;
                for (uint32_t i = 0; i < cnt; i++) {
                    uint8_t gt, mut;
                    if (!read_u8(&sr, &gt) || !is_valid_valtype(gt)) return false;
                    if (!read_u8(&sr, &mut) || mut > 1) return false;
                    mod->globals[i].type = gt;
                    mod->globals[i].is_mut = (mut == 1);
                    if (!read_init_expr(&sr, &mod->globals[i].val)) return false;
                    if (mod->globals[i].val.type != gt) return false;
                }
                break;
            }
            case 7: { // Export
                uint32_t cnt;
                if (!read_u32_leb(&sr, &cnt) || cnt > WASM_MAX_EXPORTS) return false;
                mod->nexports = cnt;
                for (uint32_t i = 0; i < cnt; i++) {
                    uint32_t nlen, idx;
                    const uint8_t *nb;
                    uint8_t kind;
                    if (!read_u32_leb(&sr, &nlen) || nlen >= 32) return false;
                    if (!read_bytes(&sr, nlen, &nb)) return false;
                    if (!read_u8(&sr, &kind) || kind > 3) return false;
                    if (!read_u32_leb(&sr, &idx)) return false;
                    memcpy(mod->exports[i].name, nb, nlen);
                    mod->exports[i].name[nlen] = '\0';
                    mod->exports[i].kind = kind;
                    mod->exports[i].idx = idx;
                }
                break;
            }
            case 8: { // Start
                uint32_t sidx;
                if (!read_u32_leb(&sr, &sidx) || sidx >= mod->nfuncs) return false;
                mod->start_func = (int32_t)sidx;
                break;
            }
            case 9: { // Element
                uint32_t cnt;
                if (!read_u32_leb(&sr, &cnt)) return false;
                for (uint32_t i = 0; i < cnt; i++) {
                    uint32_t tidx, nfunc;
                    WasmVal off;
                    if (!read_u32_leb(&sr, &tidx) || tidx != 0 || !mod->table.present) return false;
                    if (!read_init_expr(&sr, &off) || off.type != VAL_I32 || off.u.i32 < 0) return false;
                    if (!read_u32_leb(&sr, &nfunc)) return false;
                    uint32_t base = (uint32_t)off.u.i32;
                    if (base + nfunc > mod->table.size) return false;
                    for (uint32_t k = 0; k < nfunc; k++) {
                        uint32_t fidx;
                        if (!read_u32_leb(&sr, &fidx) || fidx >= mod->nfuncs) return false;
                        mod->table.elems[base + k] = (int32_t)fidx;
                    }
                }
                break;
            }
            case 10: { // Code
                uint32_t cnt;
                if (!read_u32_leb(&sr, &cnt) || cnt != mod->nfuncs) return false;
                code_count = cnt;
                for (uint32_t i = 0; i < cnt; i++) {
                    uint32_t body_sz, decl_cnt;
                    const uint8_t *body;
                    if (!read_u32_leb(&sr, &body_sz)) return false;
                    if (!read_bytes(&sr, body_sz, &body)) return false;
                    Reader br = { body, body_sz, 0 };
                    if (!read_u32_leb(&br, &decl_cnt)) return false;
                    uint32_t nloc = 0;
                    for (uint32_t d = 0; d < decl_cnt; d++) {
                        uint32_t rep;
                        uint8_t lt;
                        if (!read_u32_leb(&br, &rep) || !read_u8(&br, &lt) || !is_valid_valtype(lt)) return false;
                        if (nloc + rep > WASM_MAX_LOCALS) return false;
                        for (uint32_t k = 0; k < rep; k++) mod->funcs[i].local_types[nloc++] = lt;
                    }
                    mod->funcs[i].nlocals = nloc;
                    mod->funcs[i].code = br.buf + br.pos;
                    mod->funcs[i].code_len = br.len - br.pos;
                    if (!validate_and_index_code(mod, &mod->funcs[i])) return false;
                }
                break;
            }
            case 11: { // Data
                uint32_t cnt;
                if (!read_u32_leb(&sr, &cnt)) return false;
                for (uint32_t i = 0; i < cnt; i++) {
                    uint32_t midx, dlen;
                    WasmVal off;
                    const uint8_t *db;
                    if (!read_u32_leb(&sr, &midx) || midx != 0 || !mod->mem.present) return false;
                    if (!read_init_expr(&sr, &off) || off.type != VAL_I32 || off.u.i32 < 0) return false;
                    if (!read_u32_leb(&sr, &dlen)) return false;
                    if (!read_bytes(&sr, dlen, &db)) return false;
                    uint32_t base = (uint32_t)off.u.i32;
                    if ((uint64_t)base + dlen > mod->mem.byte_len) return false;
                    memcpy(mod->mem.data + base, db, dlen);
                }
                break;
            }
            default:
                return false;
        }
    }
    return code_count == mod->nfuncs;
}
