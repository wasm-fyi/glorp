#include "compiler.h"

/*
 * Embedded WebAssembly 1.0 MVP binary parser, structural validator, and
 * stack-machine interpreter. Verifies every emitted .wasm module from scratch
 * and executes its exported functions to validate end-to-end compiler correctness.
 */

typedef struct {
    const uint8_t *buf;
    size_t len;
    size_t pos;
    bool err;
} Reader;

static uint8_t rd_u8(Reader *r) {
    if (r->pos >= r->len) { r->err = true; return 0; }
    return r->buf[r->pos++];
}

static uint32_t rd_uleb(Reader *r) {
    uint32_t res = 0, shift = 0;
    for (int i = 0; i < 5; i++) {
        uint8_t b = rd_u8(r);
        res |= (uint32_t)(b & 0x7fu) << shift;
        if (!(b & 0x80u)) return res;
        shift += 7;
    }
    r->err = true;
    return 0;
}

static int32_t rd_sleb(Reader *r) {
    uint32_t res = 0, shift = 0;
    uint8_t b = 0;
    for (int i = 0; i < 5; i++) {
        b = rd_u8(r);
        res |= (uint32_t)(b & 0x7fu) << shift;
        shift += 7;
        if (!(b & 0x80u)) break;
    }
    if (shift < 32 && (b & 0x40u)) res |= (~0u << shift);
    return (int32_t)res;
}

typedef struct {
    uint32_t nparams;
    uint32_t nresults;
} VmType;

typedef struct {
    uint32_t type_idx;
    uint32_t num_locals; /* extra locals beyond params */
    const uint8_t *code;
    uint32_t code_len;
    /* Precomputed jump table for structured control flow:
       for every block/loop/if/else byte offset, stores matching end/else offsets */
    uint32_t *match_end;
    uint32_t *match_else;
} VmFunc;

typedef struct {
    const char *name;
    uint32_t name_len;
    uint8_t kind;
    uint32_t idx;
} VmExport;

typedef struct {
    VmType types[64];
    uint32_t ntypes;
    VmFunc funcs[64];
    uint32_t nfuncs;
    VmExport exports[64];
    uint32_t nexports;
    int32_t globals[16];
    uint32_t nglobals;
    uint8_t *mem;
    uint32_t mem_size;
} VmModule;

static bool precompute_and_validate_code(VmFunc *fn) {
    uint32_t len = fn->code_len;
    fn->match_end = (uint32_t *)glorp_calloc(len, sizeof(uint32_t));
    fn->match_else = (uint32_t *)glorp_calloc(len, sizeof(uint32_t));

    uint32_t stk_pos[64];
    uint8_t stk_op[64];
    uint32_t sp = 0;

    Reader r = { fn->code, len, 0, false };
    /* Push implicit function frame at index UINT32_MAX */
    stk_pos[sp] = UINT32_MAX;
    stk_op[sp] = 0x02;
    sp++;

    while (r.pos < r.len && !r.err) {
        uint32_t op_pos = (uint32_t)r.pos;
        uint8_t op = rd_u8(&r);
        switch (op) {
            case 0x00: case 0x01: case 0x0f: case 0x1a:
            case 0x45: case 0x46: case 0x47: case 0x48: case 0x4a: case 0x4c: case 0x4e:
            case 0x6a: case 0x6b: case 0x6c: case 0x6d: case 0x6f:
            case 0x71: case 0x72: case 0x73: case 0x74: case 0x75:
                break;
            case 0x02: case 0x03: case 0x04: {
                uint8_t bt = rd_u8(&r);
                if (bt != 0x40 && bt != 0x7f) return false;
                if (sp >= 64) return false;
                stk_pos[sp] = op_pos;
                stk_op[sp] = op;
                sp++;
                break;
            }
            case 0x05: {
                if (sp < 2 || stk_op[sp - 1] != 0x04) return false;
                fn->match_else[stk_pos[sp - 1]] = op_pos;
                stk_op[sp - 1] = 0x05;
                break;
            }
            case 0x0b: {
                if (sp == 0) return false;
                sp--;
                uint32_t open_p = stk_pos[sp];
                if (open_p != UINT32_MAX) {
                    fn->match_end[open_p] = op_pos;
                    if (fn->match_else[open_p] != 0) {
                        fn->match_end[fn->match_else[open_p]] = op_pos;
                    }
                }
                break;
            }
            case 0x0c: case 0x0d: case 0x10:
            case 0x20: case 0x21: case 0x22: case 0x23: case 0x24:
                (void)rd_uleb(&r);
                break;
            case 0x28: case 0x2c: case 0x36: case 0x3a:
                (void)rd_uleb(&r); /* align */
                (void)rd_uleb(&r); /* offset */
                break;
            case 0x41:
                (void)rd_sleb(&r);
                break;
            default:
                return false;
        }
    }
    return !r.err && sp == 0;
}

static bool parse_wasm_module(const uint8_t *buf, size_t len, VmModule *m) {
    memset(m, 0, sizeof(*m));
    if (len < 8) return false;
    if (buf[0] != 0x00 || buf[1] != 0x61 || buf[2] != 0x73 || buf[3] != 0x6d) return false;
    if (buf[4] != 0x01 || buf[5] != 0x00 || buf[6] != 0x00 || buf[7] != 0x00) return false;

    Reader r = { buf, len, 8, false };
    uint8_t prev_sec = 0;

    while (r.pos < r.len && !r.err) {
        uint8_t sec_id = rd_u8(&r);
        uint32_t sec_len = rd_uleb(&r);
        if (r.err || r.pos + sec_len > r.len) return false;
        if (sec_id != 0 && sec_id <= prev_sec) return false; /* Wasm 1.0 section order */
        if (sec_id != 0) prev_sec = sec_id;

        Reader sr = { buf + r.pos, sec_len, 0, false };
        r.pos += sec_len;

        switch (sec_id) {
            case 1: { /* Type */
                uint32_t n = rd_uleb(&sr);
                if (n > 64) return false;
                m->ntypes = n;
                for (uint32_t i = 0; i < n; i++) {
                    if (rd_u8(&sr) != 0x60) return false;
                    uint32_t np = rd_uleb(&sr);
                    for (uint32_t p = 0; p < np; p++) if (rd_u8(&sr) != 0x7f) return false;
                    uint32_t nr = rd_uleb(&sr);
                    if (nr > 1) return false; /* Wasm 1.0 single-value return */
                    for (uint32_t k = 0; k < nr; k++) if (rd_u8(&sr) != 0x7f) return false;
                    m->types[i].nparams = np;
                    m->types[i].nresults = nr;
                }
                break;
            }
            case 3: { /* Function */
                uint32_t n = rd_uleb(&sr);
                if (n > 64) return false;
                m->nfuncs = n;
                for (uint32_t i = 0; i < n; i++) {
                    uint32_t tidx = rd_uleb(&sr);
                    if (tidx >= m->ntypes) return false;
                    m->funcs[i].type_idx = tidx;
                }
                break;
            }
            case 5: { /* Memory */
                uint32_t n = rd_uleb(&sr);
                if (n != 1) return false;
                uint8_t flags = rd_u8(&sr);
                uint32_t min_p = rd_uleb(&sr);
                if (flags & 1) (void)rd_uleb(&sr);
                m->mem_size = min_p * 65536u;
                m->mem = (uint8_t *)glorp_calloc(1, m->mem_size);
                break;
            }
            case 6: { /* Global */
                uint32_t n = rd_uleb(&sr);
                if (n > 16) return false;
                m->nglobals = n;
                for (uint32_t i = 0; i < n; i++) {
                    if (rd_u8(&sr) != 0x7f) return false;
                    (void)rd_u8(&sr); /* mut */
                    if (rd_u8(&sr) != 0x41) return false;
                    m->globals[i] = rd_sleb(&sr);
                    if (rd_u8(&sr) != 0x0b) return false;
                }
                break;
            }
            case 7: { /* Export */
                uint32_t n = rd_uleb(&sr);
                if (n > 64) return false;
                m->nexports = n;
                for (uint32_t i = 0; i < n; i++) {
                    uint32_t nl = rd_uleb(&sr);
                    if (sr.pos + nl > sr.len) return false;
                    m->exports[i].name = (const char *)(sr.buf + sr.pos);
                    m->exports[i].name_len = nl;
                    sr.pos += nl;
                    m->exports[i].kind = rd_u8(&sr);
                    m->exports[i].idx = rd_uleb(&sr);
                }
                break;
            }
            case 10: { /* Code */
                uint32_t n = rd_uleb(&sr);
                if (n != m->nfuncs) return false;
                for (uint32_t i = 0; i < n; i++) {
                    uint32_t body_sz = rd_uleb(&sr);
                    if (sr.pos + body_sz > sr.len) return false;
                    Reader br = { sr.buf + sr.pos, body_sz, 0, false };
                    sr.pos += body_sz;
                    uint32_t nruns = rd_uleb(&br);
                    uint32_t extra_locals = 0;
                    for (uint32_t k = 0; k < nruns; k++) {
                        uint32_t cnt = rd_uleb(&br);
                        if (rd_u8(&br) != 0x7f) return false;
                        extra_locals += cnt;
                    }
                    if (br.err) return false;
                    m->funcs[i].num_locals = extra_locals;
                    m->funcs[i].code = br.buf + br.pos;
                    m->funcs[i].code_len = (uint32_t)(br.len - br.pos);
                    if (!precompute_and_validate_code(&m->funcs[i])) return false;
                }
                break;
            }
            case 11: { /* Data */
                uint32_t n = rd_uleb(&sr);
                for (uint32_t i = 0; i < n; i++) {
                    if (rd_uleb(&sr) != 0) return false;
                    if (rd_u8(&sr) != 0x41) return false;
                    uint32_t off = (uint32_t)rd_sleb(&sr);
                    if (rd_u8(&sr) != 0x0b) return false;
                    uint32_t dlen = rd_uleb(&sr);
                    if (sr.pos + dlen > sr.len || off + dlen > m->mem_size) return false;
                    memcpy(m->mem + off, sr.buf + sr.pos, dlen);
                    sr.pos += dlen;
                }
                break;
            }
            default:
                return false;
        }
        if (sr.err || sr.pos != sr.len) return false;
    }
    return !r.err;
}

typedef struct {
    uint8_t kind;     /* 0x02=block, 0x03=loop, 0x04=if */
    uint32_t start;   /* pc of instruction right after blocktype */
    uint32_t end_pos; /* pc of matching 0x0b END */
    uint32_t arity;   /* 0 or 1 */
    uint32_t val_sp;  /* operand stack height on entry */
} CtrlFrame;

typedef struct {
    VmModule *mod;
    int32_t vstack[1024];
    uint32_t vsp;
    uint32_t steps;
    bool err;
} VmExec;

static bool vm_call(VmExec *vm, uint32_t fidx, uint32_t depth) {
    if (depth > 96 || fidx >= vm->mod->nfuncs) { vm->err = true; return false; }
    const VmFunc *fn = &vm->mod->funcs[fidx];
    const VmType *ty = &vm->mod->types[fn->type_idx];
    uint32_t total_locals = ty->nparams + fn->num_locals;
    if (total_locals > 128 || vm->vsp < ty->nparams) { vm->err = true; return false; }

    int32_t locals[128];
    for (uint32_t i = 0; i < total_locals; i++) locals[i] = 0;
    vm->vsp -= ty->nparams;
    for (uint32_t i = 0; i < ty->nparams; i++) locals[i] = vm->vstack[vm->vsp + i];

    uint32_t base_vsp = vm->vsp;
    CtrlFrame cstk[48];
    uint32_t csp = 0;
    cstk[csp].kind = 0x02;
    cstk[csp].start = 0;
    cstk[csp].end_pos = fn->code_len - 1;
    cstk[csp].arity = ty->nresults;
    cstk[csp].val_sp = base_vsp;
    csp++;

    Reader r = { fn->code, fn->code_len, 0, false };

    while (r.pos < r.len && !vm->err) {
        if (++vm->steps > 2000000u) { vm->err = true; return false; }
        uint32_t op_pos = (uint32_t)r.pos;
        uint8_t op = rd_u8(&r);

        switch (op) {
            case 0x00: vm->err = true; return false; /* unreachable */
            case 0x01: break; /* nop */

            case 0x02: /* block */
            case 0x03: { /* loop */
                uint8_t bt = rd_u8(&r);
                cstk[csp].kind = op;
                cstk[csp].start = (uint32_t)r.pos;
                cstk[csp].end_pos = fn->match_end[op_pos];
                cstk[csp].arity = (bt == 0x7f) ? 1u : 0u;
                cstk[csp].val_sp = vm->vsp;
                csp++;
                break;
            }
            case 0x04: { /* if */
                uint8_t bt = rd_u8(&r);
                int32_t cond = vm->vstack[--vm->vsp];
                uint32_t end_p = fn->match_end[op_pos];
                uint32_t else_p = fn->match_else[op_pos];
                if (cond != 0) {
                    cstk[csp].kind = 0x04;
                    cstk[csp].start = (uint32_t)r.pos;
                    cstk[csp].end_pos = end_p;
                    cstk[csp].arity = (bt == 0x7f) ? 1u : 0u;
                    cstk[csp].val_sp = vm->vsp;
                    csp++;
                } else if (else_p != 0) {
                    cstk[csp].kind = 0x04;
                    cstk[csp].start = else_p + 1;
                    cstk[csp].end_pos = end_p;
                    cstk[csp].arity = (bt == 0x7f) ? 1u : 0u;
                    cstk[csp].val_sp = vm->vsp;
                    csp++;
                    r.pos = else_p + 1;
                } else {
                    r.pos = end_p + 1;
                }
                break;
            }
            case 0x05: { /* else (reached after finishing then-branch) */
                uint32_t end_p = cstk[csp - 1].end_pos;
                csp--;
                r.pos = end_p + 1;
                break;
            }
            case 0x0b: { /* end */
                csp--;
                if (csp == 0) return true;
                break;
            }
            case 0x0c: /* br */
            case 0x0d: { /* br_if */
                uint32_t rel = rd_uleb(&r);
                bool take = true;
                if (op == 0x0d) take = (vm->vstack[--vm->vsp] != 0);
                if (take) {
                    if (rel >= csp) { vm->err = true; return false; }
                    uint32_t target_idx = csp - 1 - rel;
                    CtrlFrame tf = cstk[target_idx];
                    if (tf.kind == 0x03) {
                        /* loop branch: keep loop frame on stack, jump to loop start */
                        vm->vsp = tf.val_sp;
                        csp = target_idx + 1;
                        r.pos = tf.start;
                    } else {
                        /* block/if/func branch: preserve arity result, pop frame */
                        int32_t retv = (tf.arity > 0) ? vm->vstack[vm->vsp - 1] : 0;
                        vm->vsp = tf.val_sp;
                        if (tf.arity > 0) vm->vstack[vm->vsp++] = retv;
                        csp = target_idx;
                        if (csp == 0) return true;
                        r.pos = tf.end_pos + 1;
                    }
                }
                break;
            }
            case 0x0f: { /* return */
                int32_t retv = (ty->nresults > 0) ? vm->vstack[vm->vsp - 1] : 0;
                vm->vsp = base_vsp;
                if (ty->nresults > 0) vm->vstack[vm->vsp++] = retv;
                return true;
            }
            case 0x10: { /* call */
                uint32_t callee = rd_uleb(&r);
                if (!vm_call(vm, callee, depth + 1)) return false;
                break;
            }
            case 0x1a: vm->vsp--; break; /* drop */
            case 0x20: vm->vstack[vm->vsp++] = locals[rd_uleb(&r)]; break;
            case 0x21: locals[rd_uleb(&r)] = vm->vstack[--vm->vsp]; break;
            case 0x22: locals[rd_uleb(&r)] = vm->vstack[vm->vsp - 1]; break;
            case 0x23: vm->vstack[vm->vsp++] = vm->mod->globals[rd_uleb(&r)]; break;
            case 0x24: vm->mod->globals[rd_uleb(&r)] = vm->vstack[--vm->vsp]; break;
            case 0x28: { /* i32.load */
                (void)rd_uleb(&r);
                uint32_t off = rd_uleb(&r);
                uint32_t addr = (uint32_t)vm->vstack[vm->vsp - 1] + off;
                if (addr + 4 > vm->mod->mem_size) { vm->err = true; return false; }
                const uint8_t *p = vm->mod->mem + addr;
                uint32_t v = (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
                vm->vstack[vm->vsp - 1] = (int32_t)v;
                break;
            }
            case 0x2c: { /* i32.load8_s */
                (void)rd_uleb(&r);
                uint32_t off = rd_uleb(&r);
                uint32_t addr = (uint32_t)vm->vstack[vm->vsp - 1] + off;
                if (addr + 1 > vm->mod->mem_size) { vm->err = true; return false; }
                vm->vstack[vm->vsp - 1] = (int32_t)(int8_t)vm->mod->mem[addr];
                break;
            }
            case 0x36: { /* i32.store */
                (void)rd_uleb(&r);
                uint32_t off = rd_uleb(&r);
                uint32_t v = (uint32_t)vm->vstack[--vm->vsp];
                uint32_t addr = (uint32_t)vm->vstack[--vm->vsp] + off;
                if (addr + 4 > vm->mod->mem_size) { vm->err = true; return false; }
                uint8_t *p = vm->mod->mem + addr;
                p[0] = (uint8_t)(v & 0xff);
                p[1] = (uint8_t)((v >> 8) & 0xff);
                p[2] = (uint8_t)((v >> 16) & 0xff);
                p[3] = (uint8_t)((v >> 24) & 0xff);
                break;
            }
            case 0x3a: { /* i32.store8 */
                (void)rd_uleb(&r);
                uint32_t off = rd_uleb(&r);
                uint32_t v = (uint32_t)vm->vstack[--vm->vsp];
                uint32_t addr = (uint32_t)vm->vstack[--vm->vsp] + off;
                if (addr + 1 > vm->mod->mem_size) { vm->err = true; return false; }
                vm->mod->mem[addr] = (uint8_t)(v & 0xff);
                break;
            }
            case 0x41: vm->vstack[vm->vsp++] = rd_sleb(&r); break;
            case 0x45: vm->vstack[vm->vsp - 1] = (vm->vstack[vm->vsp - 1] == 0) ? 1 : 0; break;
            case 0x46: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] = (vm->vstack[vm->vsp - 1] == b); break; }
            case 0x47: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] = (vm->vstack[vm->vsp - 1] != b); break; }
            case 0x48: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] = (vm->vstack[vm->vsp - 1] < b); break; }
            case 0x4a: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] = (vm->vstack[vm->vsp - 1] > b); break; }
            case 0x4c: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] = (vm->vstack[vm->vsp - 1] <= b); break; }
            case 0x4e: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] = (vm->vstack[vm->vsp - 1] >= b); break; }
            case 0x6a: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] = (int32_t)((uint32_t)vm->vstack[vm->vsp - 1] + (uint32_t)b); break; }
            case 0x6b: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] = (int32_t)((uint32_t)vm->vstack[vm->vsp - 1] - (uint32_t)b); break; }
            case 0x6c: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] = (int32_t)((uint32_t)vm->vstack[vm->vsp - 1] * (uint32_t)b); break; }
            case 0x6d: {
                int32_t b = vm->vstack[--vm->vsp];
                int32_t a = vm->vstack[vm->vsp - 1];
                if (b == 0 || (a == INT32_MIN && b == -1)) { vm->err = true; return false; }
                vm->vstack[vm->vsp - 1] = a / b;
                break;
            }
            case 0x6f: {
                int32_t b = vm->vstack[--vm->vsp];
                int32_t a = vm->vstack[vm->vsp - 1];
                if (b == 0) { vm->err = true; return false; }
                vm->vstack[vm->vsp - 1] = (a == INT32_MIN && b == -1) ? 0 : (a % b);
                break;
            }
            case 0x71: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] &= b; break; }
            case 0x72: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] |= b; break; }
            case 0x73: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] ^= b; break; }
            case 0x74: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] = (int32_t)((uint32_t)vm->vstack[vm->vsp - 1] << (b & 31)); break; }
            case 0x75: { int32_t b = vm->vstack[--vm->vsp]; vm->vstack[vm->vsp - 1] >>= (b & 31); break; }
            default: vm->err = true; return false;
        }
    }
    return !vm->err;
}

bool mc_wasm_verify_and_run(const uint8_t *wasm, size_t len, const char *entry_name,
                            const int32_t *args, uint32_t nargs, int32_t *out_ret,
                            uint32_t *out_steps) {
    VmModule mod;
    if (!parse_wasm_module(wasm, len, &mod)) return false;

    uint32_t elen = (uint32_t)strlen(entry_name);
    uint32_t fidx = UINT32_MAX;
    for (uint32_t i = 0; i < mod.nexports; i++) {
        if (mod.exports[i].kind == 0 && mod.exports[i].name_len == elen &&
            memcmp(mod.exports[i].name, entry_name, elen) == 0) {
            fidx = mod.exports[i].idx;
            break;
        }
    }
    if (fidx == UINT32_MAX || fidx >= mod.nfuncs) return false;
    const VmType *ty = &mod.types[mod.funcs[fidx].type_idx];
    if (ty->nparams != nargs || ty->nresults != 1) return false;

    VmExec vm;
    vm.mod = &mod;
    vm.vsp = 0;
    vm.steps = 0;
    vm.err = false;
    for (uint32_t i = 0; i < nargs; i++) vm.vstack[vm.vsp++] = args[i];

    int32_t sp_before = mod.globals[0];
    if (!vm_call(&vm, fidx, 0) || vm.err || vm.vsp != 1) return false;
    /* Verify shadow stack pointer is strictly balanced after return! */
    if (mod.globals[0] != sp_before) return false;

    *out_ret = vm.vstack[0];
    if (out_steps) *out_steps = vm.steps;
    return true;
}
