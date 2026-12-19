#include "wasm_ir.h"
#include "glorp_shim.h"
#include <string.h>

void buf_init(ByteBuf *b, uint32_t initial_cap) {
    if (initial_cap < 64) initial_cap = 64;
    b->data = (uint8_t *)glorp_malloc(initial_cap);
    b->len = 0;
    b->cap = b->data ? initial_cap : 0;
}

static void buf_grow(ByteBuf *b, uint32_t need) {
    if (b->len + need <= b->cap) return;
    uint32_t ncap = b->cap ? b->cap * 2 : 128;
    while (ncap < b->len + need) ncap *= 2;
    uint8_t *nd = (uint8_t *)glorp_realloc(b->data, ncap);
    if (!nd) return;
    b->data = nd;
    b->cap = ncap;
}

void buf_push(ByteBuf *b, uint8_t v) {
    buf_grow(b, 1);
    if (b->len < b->cap) b->data[b->len++] = v;
}

void buf_append(ByteBuf *b, const uint8_t *src, uint32_t n) {
    if (n == 0) return;
    buf_grow(b, n);
    if (b->len + n <= b->cap) {
        memcpy(b->data + b->len, src, n);
        b->len += n;
    }
}

void buf_uleb(ByteBuf *b, uint32_t v) {
    do {
        uint8_t byte = (uint8_t)(v & 0x7Fu);
        v >>= 7;
        if (v != 0) byte |= 0x80u;
        buf_push(b, byte);
    } while (v != 0);
}

void buf_sleb(ByteBuf *b, int64_t v) {
    for (;;) {
        uint8_t byte = (uint8_t)(v & 0x7F);
        v >>= 7;
        bool done = ((v == 0 && (byte & 0x40) == 0) ||
                     (v == -1 && (byte & 0x40) != 0));
        if (!done) byte |= 0x80u;
        buf_push(b, byte);
        if (done) break;
    }
}

void buf_section(ByteBuf *dst, uint8_t sec_id, const ByteBuf *payload) {
    buf_push(dst, sec_id);
    buf_uleb(dst, payload->len);
    buf_append(dst, payload->data, payload->len);
}

/* Helpers for emitting Wasm instructions into a function body */
static void emit_op(ByteBuf *b, uint8_t op) { buf_push(b, op); }
static void emit_u(ByteBuf *b, uint8_t op, uint32_t imm) {
    buf_push(b, op);
    buf_uleb(b, imm);
}
static void emit_i32(ByteBuf *b, int32_t v) {
    buf_push(b, OP_I32_CONST);
    buf_sleb(b, v);
}
static void emit_block(ByteBuf *b, uint8_t op, uint8_t bt) {
    buf_push(b, op);
    buf_push(b, bt);
}
static void emit_call_ind(ByteBuf *b, uint32_t type_idx, uint32_t tbl_idx) {
    buf_push(b, OP_CALL_INDIRECT);
    buf_uleb(b, type_idx);
    buf_uleb(b, tbl_idx);
}
static void emit_mem(ByteBuf *b, uint8_t op, uint32_t align, uint32_t off) {
    buf_push(b, op);
    buf_uleb(b, align);
    buf_uleb(b, off);
}
static void emit_str(ByteBuf *b, const char *s) {
    uint32_t n = (uint32_t)strlen(s);
    buf_uleb(b, n);
    buf_append(b, (const uint8_t *)s, n);
}

static void finalize_func_body(ByteBuf *code_sec, uint32_t n_i32_locals, const ByteBuf *insns) {
    ByteBuf body;
    buf_init(&body, insns->len + 16);
    if (n_i32_locals > 0) {
        buf_uleb(&body, 1); /* 1 local group */
        buf_uleb(&body, n_i32_locals);
        buf_push(&body, VAL_I32);
    } else {
        buf_uleb(&body, 0);
    }
    buf_append(&body, insns->data, insns->len);
    buf_push(&body, OP_END);
    buf_uleb(code_sec, body.len);
    buf_append(code_sec, body.data, body.len);
}

static void write_header(ByteBuf *out) {
    static const uint8_t hdr[8] = {0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00};
    buf_append(out, hdr, 8);
}

static void add_func_type(ByteBuf *ts, uint32_t nparams, uint32_t nresults) {
    buf_push(ts, 0x60);
    buf_uleb(ts, nparams);
    for (uint32_t i = 0; i < nparams; i++) buf_push(ts, VAL_I32);
    buf_uleb(ts, nresults);
    for (uint32_t i = 0; i < nresults; i++) buf_push(ts, VAL_I32);
}

static void add_std_globals(ByteBuf *gs, uint32_t base_addr, uint32_t stride, uint32_t seed) {
    /* 4 immutable i32 base/offset globals + 1 mutable state global.
       Globals 1..3 have offsets relative to global 0 so extended-const pass can fold them! */
    buf_uleb(gs, 5);
    /* g0: base address (immutable) */
    buf_push(gs, VAL_I32); buf_push(gs, 0);
    emit_i32(gs, (int32_t)base_addr); emit_op(gs, OP_END);
    /* g1: base + stride */
    buf_push(gs, VAL_I32); buf_push(gs, 0);
    emit_i32(gs, (int32_t)(base_addr + stride)); emit_op(gs, OP_END);
    /* g2: base + 2*stride */
    buf_push(gs, VAL_I32); buf_push(gs, 0);
    emit_i32(gs, (int32_t)(base_addr + stride * 2u)); emit_op(gs, OP_END);
    /* g3: base + 3*stride + (seed & 63) */
    buf_push(gs, VAL_I32); buf_push(gs, 0);
    emit_i32(gs, (int32_t)(base_addr + stride * 3u + (seed & 63u))); emit_op(gs, OP_END);
    /* g4: mutable accumulator */
    buf_push(gs, VAL_I32); buf_push(gs, 1);
    emit_i32(gs, (int32_t)(seed ^ 0x1357u)); emit_op(gs, OP_END);
}

static void add_std_data(ByteBuf *ds, uint32_t base_addr, uint32_t stride, uint32_t seed) {
    buf_uleb(ds, 3);
    for (uint32_t s = 0; s < 3; s++) {
        buf_uleb(ds, 0); /* memory 0 */
        emit_i32(ds, (int32_t)(base_addr + s * stride));
        emit_op(ds, OP_END);
        uint32_t dlen = 24;
        buf_uleb(ds, dlen);
        for (uint32_t i = 0; i < dlen; i++) {
            buf_push(ds, (uint8_t)(((seed + s * 37u + i * 17u) ^ (i << 3)) & 0xFFu));
        }
    }
}

/* =========================================================================
 * Module 0: Mutual-Recursive State Machine & Tail-Call Math
 * Functions:
 *   f0(n, acc): tail-recursive Collatz-like step -> calls f1 or f0 in tail pos
 *   f1(n, acc): odd-branch mutual recursion -> tail-calls f0
 *   f2(a, b):   tail-recursive Euclid GCD
 *   f3(state, n, acc): indirect tail-call dispatcher through table[0..1]
 *   f4(x):      driver invoking f0, f2, f3 in a hot loop
 * ========================================================================= */
static void build_mod_recursive_dispatch(uint32_t seed, ByteBuf *out) {
    write_header(out);
    ByteBuf ts, fs, tbl, mem, gs, ex, el, cs, ds;
    buf_init(&ts, 64); buf_init(&fs, 32); buf_init(&tbl, 16);
    buf_init(&mem, 16); buf_init(&gs, 64); buf_init(&ex, 64);
    buf_init(&el, 32); buf_init(&cs, 512); buf_init(&ds, 128);

    /* Types: t0=(i32,i32)->i32, t1=(i32,i32,i32)->i32, t2=(i32)->i32 */
    buf_uleb(&ts, 3);
    add_func_type(&ts, 2, 1);
    add_func_type(&ts, 3, 1);
    add_func_type(&ts, 1, 1);

    /* Functions: 5 funcs */
    buf_uleb(&fs, 5);
    buf_uleb(&fs, 0); buf_uleb(&fs, 0); buf_uleb(&fs, 0);
    buf_uleb(&fs, 1); buf_uleb(&fs, 2);

    /* Table: 4 funcrefs */
    buf_uleb(&tbl, 1); buf_push(&tbl, 0x70); buf_push(&tbl, 0x00); buf_uleb(&tbl, 4);

    /* Memory: 1 page */
    buf_uleb(&mem, 1); buf_push(&mem, 0x00); buf_uleb(&mem, 1);

    add_std_globals(&gs, 1024, 64, seed);

    /* Exports */
    buf_uleb(&ex, 2);
    emit_str(&ex, "run"); buf_push(&ex, 0); buf_uleb(&ex, 4);
    emit_str(&ex, "gcd"); buf_push(&ex, 0); buf_uleb(&ex, 2);

    /* Element: table[0..3] = {f0, f1, f2, f0} */
    buf_uleb(&el, 1); buf_uleb(&el, 0);
    emit_i32(&el, 0); emit_op(&el, OP_END);
    buf_uleb(&el, 4);
    buf_uleb(&el, 0); buf_uleb(&el, 1); buf_uleb(&el, 2); buf_uleb(&el, 0);

    /* Code section */
    buf_uleb(&cs, 5);
    ByteBuf b;

    /* f0(n, acc): if (n <= 1) return acc; if (n & 1) return f1(n, acc); return f0(n >> 1, acc + n); */
    buf_init(&b, 128);
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 1); emit_op(&b, OP_I32_LE_S);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_u(&b, OP_LOCAL_GET, 1);
      emit_op(&b, OP_RETURN);
    emit_op(&b, OP_END);
    /* Cold guard: n < 0 -> trap */
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 0); emit_op(&b, OP_I32_LT_S);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_op(&b, OP_UNREACHABLE);
    emit_op(&b, OP_END);
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 1); emit_op(&b, OP_I32_AND);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_u(&b, OP_LOCAL_GET, 0);
      emit_u(&b, OP_LOCAL_GET, 1);
      emit_i32(&b, 3); emit_i32(&b, 4); emit_op(&b, OP_I32_ADD); /* constant fold target */
      emit_op(&b, OP_I32_ADD);
      emit_u(&b, OP_CALL, 1);
      emit_op(&b, OP_RETURN);
    emit_op(&b, OP_END);
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 1); emit_op(&b, OP_I32_SHR_U);
    emit_u(&b, OP_LOCAL_GET, 1); emit_u(&b, OP_LOCAL_GET, 0); emit_op(&b, OP_I32_ADD);
    emit_u(&b, OP_CALL, 0);
    finalize_func_body(&cs, 0, &b);

    /* f1(n, acc): tail-calls f0((n - 1) >> 1, acc ^ n) */
    buf_init(&b, 96);
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 1); emit_op(&b, OP_I32_SUB);
    emit_i32(&b, 1); emit_op(&b, OP_I32_SHR_U);
    emit_u(&b, OP_LOCAL_GET, 1); emit_u(&b, OP_LOCAL_GET, 0); emit_op(&b, OP_I32_XOR);
    emit_u(&b, OP_CALL, 0);
    emit_op(&b, OP_RETURN);
    emit_op(&b, OP_NOP); /* dead instruction after return */
    finalize_func_body(&cs, 0, &b);

    /* f2(a, b): Euclid GCD tail recursion */
    buf_init(&b, 96);
    emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_I32_EQZ);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_u(&b, OP_LOCAL_GET, 0);
      emit_op(&b, OP_RETURN);
    emit_op(&b, OP_END);
    emit_u(&b, OP_LOCAL_GET, 1);
    emit_u(&b, OP_LOCAL_GET, 0); emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_I32_REM_S);
    emit_u(&b, OP_CALL, 2);
    finalize_func_body(&cs, 0, &b);

    /* f3(state, n, acc): indirect tail call via table */
    buf_init(&b, 96);
    emit_u(&b, OP_LOCAL_GET, 1);
    emit_u(&b, OP_LOCAL_GET, 2);
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 3); emit_op(&b, OP_I32_AND);
    emit_call_ind(&b, 0, 0);
    emit_op(&b, OP_RETURN);
    finalize_func_body(&cs, 0, &b);

    /* f4(x): hot loop calling f0, f2, f3 */
    buf_init(&b, 192);
    /* locals: 1=i, 2=sum */
    emit_i32(&b, 0); emit_u(&b, OP_LOCAL_SET, 1);
    emit_i32(&b, (int32_t)(seed & 255u)); emit_u(&b, OP_LOCAL_SET, 2);
    emit_block(&b, OP_BLOCK, VAL_VOID);
      emit_block(&b, OP_LOOP, VAL_VOID);
        emit_u(&b, OP_LOCAL_GET, 1); emit_u(&b, OP_LOCAL_GET, 0); emit_op(&b, OP_I32_GE_S);
        emit_u(&b, OP_BR_IF, 1);
        emit_u(&b, OP_LOCAL_GET, 2);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 17); emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_LOCAL_GET, 2);
        emit_u(&b, OP_CALL, 0);
        emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 3); emit_op(&b, OP_I32_AND);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 9); emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_LOCAL_GET, 2);
        emit_u(&b, OP_CALL, 3);
        emit_op(&b, OP_I32_XOR);
        emit_u(&b, OP_LOCAL_SET, 2);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 1); emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_LOCAL_SET, 1);
        emit_u(&b, OP_BR, 0);
      emit_op(&b, OP_END);
    emit_op(&b, OP_END);
    emit_u(&b, OP_LOCAL_GET, 2);
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 13); emit_op(&b, OP_I32_ADD);
    emit_u(&b, OP_CALL, 2);
    finalize_func_body(&cs, 2, &b);

    add_std_data(&ds, 1024, 64, seed);

    buf_section(out, SEC_TYPE, &ts);
    buf_section(out, SEC_FUNCTION, &fs);
    buf_section(out, SEC_TABLE, &tbl);
    buf_section(out, SEC_MEMORY, &mem);
    buf_section(out, SEC_GLOBAL, &gs);
    buf_section(out, SEC_EXPORT, &ex);
    buf_section(out, SEC_ELEMENT, &el);
    buf_section(out, SEC_CODE, &cs);
    buf_section(out, SEC_DATA, &ds);
}

/* =========================================================================
 * Module 1: Binary Search + Partition + Bounds-Guarded Array Kernel
 * ========================================================================= */
static void build_mod_sort_search(uint32_t seed, ByteBuf *out) {
    write_header(out);
    ByteBuf ts, fs, mem, gs, ex, cs, ds;
    buf_init(&ts, 64); buf_init(&fs, 32); buf_init(&mem, 16);
    buf_init(&gs, 64); buf_init(&ex, 64); buf_init(&cs, 512); buf_init(&ds, 128);

    buf_uleb(&ts, 2);
    add_func_type(&ts, 3, 1); /* t0: (lo, hi, target) -> idx */
    add_func_type(&ts, 1, 1); /* t1: (n) -> checksum */

    buf_uleb(&fs, 3);
    buf_uleb(&fs, 0); buf_uleb(&fs, 0); buf_uleb(&fs, 1);

    buf_uleb(&mem, 1); buf_push(&mem, 0x00); buf_uleb(&mem, 2);
    add_std_globals(&gs, 2048, 128, seed);

    buf_uleb(&ex, 1);
    emit_str(&ex, "run"); buf_push(&ex, 0); buf_uleb(&ex, 2);

    buf_uleb(&cs, 3);
    ByteBuf b;

    /* f0(lo, hi, target): tail-recursive binary search over virtual sorted array val(i)=i*3+7 */
    buf_init(&b, 192);
    /* local 3 = mid, local 4 = val */
    emit_u(&b, OP_LOCAL_GET, 0); emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_I32_GT_S);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_i32(&b, -1); emit_op(&b, OP_RETURN);
    emit_op(&b, OP_END);
    /* Cold sanity check */
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 0); emit_op(&b, OP_I32_LT_S);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_op(&b, OP_UNREACHABLE);
    emit_op(&b, OP_END);
    emit_u(&b, OP_LOCAL_GET, 0); emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_I32_ADD);
    emit_i32(&b, 1); emit_op(&b, OP_I32_SHR_S);
    emit_u(&b, OP_LOCAL_TEE, 3);
    emit_i32(&b, 3); emit_op(&b, OP_I32_MUL);
    emit_i32(&b, 2); emit_i32(&b, 5); emit_op(&b, OP_I32_ADD);
    emit_op(&b, OP_I32_ADD);
    emit_u(&b, OP_LOCAL_TEE, 4);
    emit_u(&b, OP_LOCAL_GET, 2); emit_op(&b, OP_I32_EQ);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_u(&b, OP_LOCAL_GET, 3); emit_op(&b, OP_RETURN);
    emit_op(&b, OP_END);
    emit_u(&b, OP_LOCAL_GET, 4); emit_u(&b, OP_LOCAL_GET, 2); emit_op(&b, OP_I32_LT_S);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_u(&b, OP_LOCAL_GET, 3); emit_i32(&b, 1); emit_op(&b, OP_I32_ADD);
      emit_u(&b, OP_LOCAL_GET, 1);
      emit_u(&b, OP_LOCAL_GET, 2);
      emit_u(&b, OP_CALL, 0);
      emit_op(&b, OP_RETURN);
    emit_op(&b, OP_END);
    emit_u(&b, OP_LOCAL_GET, 0);
    emit_u(&b, OP_LOCAL_GET, 3); emit_i32(&b, 1); emit_op(&b, OP_I32_SUB);
    emit_u(&b, OP_LOCAL_GET, 2);
    emit_u(&b, OP_CALL, 0);
    finalize_func_body(&cs, 2, &b);

    /* f1(lo, hi, acc): range checksum with loop + guard */
    buf_init(&b, 160);
    emit_block(&b, OP_BLOCK, VAL_VOID);
      emit_block(&b, OP_LOOP, VAL_VOID);
        emit_u(&b, OP_LOCAL_GET, 0); emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_I32_GE_S);
        emit_u(&b, OP_BR_IF, 1);
        emit_u(&b, OP_LOCAL_GET, 2);
        emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 31); emit_op(&b, OP_I32_MUL);
        emit_op(&b, OP_I32_XOR);
        emit_u(&b, OP_LOCAL_SET, 2);
        emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 1); emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_LOCAL_SET, 0);
        emit_u(&b, OP_BR, 0);
      emit_op(&b, OP_END);
    emit_op(&b, OP_END);
    emit_u(&b, OP_LOCAL_GET, 2);
    finalize_func_body(&cs, 0, &b);

    /* f2(n): driver performing n binary searches */
    buf_init(&b, 192);
    emit_i32(&b, 0); emit_u(&b, OP_LOCAL_SET, 1);
    emit_i32(&b, (int32_t)(seed ^ 0x55AAu)); emit_u(&b, OP_LOCAL_SET, 2);
    emit_block(&b, OP_BLOCK, VAL_VOID);
      emit_block(&b, OP_LOOP, VAL_VOID);
        emit_u(&b, OP_LOCAL_GET, 1); emit_u(&b, OP_LOCAL_GET, 0); emit_op(&b, OP_I32_GE_S);
        emit_u(&b, OP_BR_IF, 1);
        emit_u(&b, OP_LOCAL_GET, 2);
        emit_i32(&b, 0); emit_i32(&b, 63);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 3); emit_op(&b, OP_I32_MUL); emit_i32(&b, 7); emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_CALL, 0);
        emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_LOCAL_SET, 2);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 1); emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_LOCAL_SET, 1);
        emit_u(&b, OP_BR, 0);
      emit_op(&b, OP_END);
    emit_op(&b, OP_END);
    emit_i32(&b, 0); emit_u(&b, OP_LOCAL_GET, 0); emit_u(&b, OP_LOCAL_GET, 2);
    emit_u(&b, OP_CALL, 1);
    finalize_func_body(&cs, 2, &b);

    add_std_data(&ds, 2048, 128, seed);

    buf_section(out, SEC_TYPE, &ts);
    buf_section(out, SEC_FUNCTION, &fs);
    buf_section(out, SEC_MEMORY, &mem);
    buf_section(out, SEC_GLOBAL, &gs);
    buf_section(out, SEC_EXPORT, &ex);
    buf_section(out, SEC_CODE, &cs);
    buf_section(out, SEC_DATA, &ds);
}

/* =========================================================================
 * Module 2: Bytecode VM with br_table Dispatch & Indirect Tail Handlers
 * ========================================================================= */
static void build_mod_bytecode_vm(uint32_t seed, ByteBuf *out) {
    write_header(out);
    ByteBuf ts, fs, tbl, mem, gs, ex, el, cs, ds;
    buf_init(&ts, 64); buf_init(&fs, 32); buf_init(&tbl, 16);
    buf_init(&mem, 16); buf_init(&gs, 64); buf_init(&ex, 64);
    buf_init(&el, 32); buf_init(&cs, 640); buf_init(&ds, 128);

    buf_uleb(&ts, 2);
    add_func_type(&ts, 3, 1); /* t0: (pc, acc, steps) -> acc */
    add_func_type(&ts, 1, 1); /* t1: (steps) -> acc */

    buf_uleb(&fs, 5);
    buf_uleb(&fs, 0); buf_uleb(&fs, 0); buf_uleb(&fs, 0); buf_uleb(&fs, 0);
    buf_uleb(&fs, 1);

    buf_uleb(&tbl, 1); buf_push(&tbl, 0x70); buf_push(&tbl, 0x00); buf_uleb(&tbl, 4);
    buf_uleb(&mem, 1); buf_push(&mem, 0x00); buf_uleb(&mem, 1);
    add_std_globals(&gs, 4096, 256, seed);

    buf_uleb(&ex, 1);
    emit_str(&ex, "run"); buf_push(&ex, 0); buf_uleb(&ex, 4);

    buf_uleb(&el, 1); buf_uleb(&el, 0);
    emit_i32(&el, 0); emit_op(&el, OP_END);
    buf_uleb(&el, 4);
    buf_uleb(&el, 0); buf_uleb(&el, 1); buf_uleb(&el, 2); buf_uleb(&el, 3);

    buf_uleb(&cs, 5);
    ByteBuf b;

    /* Handlers f0..f3: each updates acc, decrements steps, and tail-dispatches next handler via call_indirect */
    for (uint32_t h = 0; h < 4; h++) {
        buf_init(&b, 128);
        emit_u(&b, OP_LOCAL_GET, 2); emit_i32(&b, 0); emit_op(&b, OP_I32_LE_S);
        emit_block(&b, OP_IF, VAL_VOID);
          emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_RETURN);
        emit_op(&b, OP_END);
        /* Next pc */
        emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 1); emit_op(&b, OP_I32_ADD);
        /* Updated acc */
        emit_u(&b, OP_LOCAL_GET, 1);
        emit_i32(&b, (int32_t)(h * 7u + 3u));
        emit_op(&b, (h & 1) ? OP_I32_XOR : OP_I32_ADD);
        emit_u(&b, OP_LOCAL_GET, 0); emit_op(&b, OP_I32_ADD);
        /* steps - 1 */
        emit_u(&b, OP_LOCAL_GET, 2); emit_i32(&b, 1); emit_op(&b, OP_I32_SUB);
        /* next handler index = (pc + h + 1) & 3 */
        emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, (int32_t)(h + 1u)); emit_op(&b, OP_I32_ADD);
        emit_i32(&b, 3); emit_op(&b, OP_I32_AND);
        emit_call_ind(&b, 0, 0);
        emit_op(&b, OP_RETURN);
        finalize_func_body(&cs, 0, &b);
    }

    /* f4(steps): br_table pre-pass + indirect tail dispatch */
    buf_init(&b, 256);
    emit_i32(&b, 0); emit_u(&b, OP_LOCAL_SET, 1); /* local 1 = acc */
    emit_i32(&b, 0); emit_u(&b, OP_LOCAL_SET, 2); /* local 2 = i */
    emit_block(&b, OP_BLOCK, VAL_VOID);
      emit_block(&b, OP_LOOP, VAL_VOID);
        emit_u(&b, OP_LOCAL_GET, 2); emit_u(&b, OP_LOCAL_GET, 0); emit_op(&b, OP_I32_GE_S);
        emit_u(&b, OP_BR_IF, 1);
        emit_block(&b, OP_BLOCK, VAL_VOID);
          emit_block(&b, OP_BLOCK, VAL_VOID);
            emit_block(&b, OP_BLOCK, VAL_VOID);
              emit_u(&b, OP_LOCAL_GET, 2); emit_i32(&b, 3); emit_op(&b, OP_I32_AND);
              buf_push(&b, OP_BR_TABLE);
              buf_uleb(&b, 3);
              buf_uleb(&b, 0); buf_uleb(&b, 1); buf_uleb(&b, 2); buf_uleb(&b, 2);
            emit_op(&b, OP_END);
            emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 11); emit_op(&b, OP_I32_ADD);
            emit_u(&b, OP_LOCAL_SET, 1);
            emit_u(&b, OP_BR, 1);
          emit_op(&b, OP_END);
          emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 5); emit_op(&b, OP_I32_XOR);
          emit_u(&b, OP_LOCAL_SET, 1);
        emit_op(&b, OP_END);
        emit_u(&b, OP_LOCAL_GET, 2); emit_i32(&b, 1); emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_LOCAL_SET, 2);
        emit_u(&b, OP_BR, 0);
      emit_op(&b, OP_END);
    emit_op(&b, OP_END);
    emit_i32(&b, 0); emit_u(&b, OP_LOCAL_GET, 1); emit_u(&b, OP_LOCAL_GET, 0);
    emit_u(&b, OP_CALL, 0);
    finalize_func_body(&cs, 2, &b);

    add_std_data(&ds, 4096, 256, seed);

    buf_section(out, SEC_TYPE, &ts);
    buf_section(out, SEC_FUNCTION, &fs);
    buf_section(out, SEC_TABLE, &tbl);
    buf_section(out, SEC_MEMORY, &mem);
    buf_section(out, SEC_GLOBAL, &gs);
    buf_section(out, SEC_EXPORT, &ex);
    buf_section(out, SEC_ELEMENT, &el);
    buf_section(out, SEC_CODE, &cs);
    buf_section(out, SEC_DATA, &ds);
}

/* =========================================================================
 * Module 3: AST Expression Evaluator with Tail Let-Bindings & Constant Folding
 * ========================================================================= */
static void build_mod_ast_eval(uint32_t seed, ByteBuf *out) {
    write_header(out);
    ByteBuf ts, fs, mem, gs, ex, cs, ds;
    buf_init(&ts, 64); buf_init(&fs, 32); buf_init(&mem, 16);
    buf_init(&gs, 64); buf_init(&ex, 64); buf_init(&cs, 512); buf_init(&ds, 128);

    buf_uleb(&ts, 2);
    add_func_type(&ts, 3, 1); /* t0: (depth, env, acc) -> val */
    add_func_type(&ts, 1, 1); /* t1: (n) -> val */

    buf_uleb(&fs, 3);
    buf_uleb(&fs, 0); buf_uleb(&fs, 0); buf_uleb(&fs, 1);

    buf_uleb(&mem, 1); buf_push(&mem, 0x00); buf_uleb(&mem, 1);
    add_std_globals(&gs, 8192, 64, seed);

    buf_uleb(&ex, 1);
    emit_str(&ex, "run"); buf_push(&ex, 0); buf_uleb(&ex, 2);

    buf_uleb(&cs, 3);
    ByteBuf b;

    /* f0(depth, env, acc): eval binary/let node, tail-calls f1 or f0 */
    buf_init(&b, 192);
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 0); emit_op(&b, OP_I32_LE_S);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_u(&b, OP_LOCAL_GET, 2); emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_I32_XOR);
      emit_op(&b, OP_RETURN);
    emit_op(&b, OP_END);
    /* Constant fold pairs inside expression evaluation */
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 1); emit_op(&b, OP_I32_SUB);
    emit_u(&b, OP_LOCAL_GET, 1);
    emit_i32(&b, 6); emit_i32(&b, 7); emit_op(&b, OP_I32_MUL);
    emit_op(&b, OP_I32_ADD);
    emit_u(&b, OP_LOCAL_GET, 2); emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_I32_ADD);
    emit_u(&b, OP_CALL, 1);
    finalize_func_body(&cs, 0, &b);

    /* f1(depth, env, acc): eval unary/shift node, tail-calls f0 */
    buf_init(&b, 128);
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 1); emit_op(&b, OP_I32_SUB);
    emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 1); emit_op(&b, OP_I32_SHR_U);
    emit_u(&b, OP_LOCAL_GET, 2); emit_i32(&b, 19); emit_op(&b, OP_I32_MUL);
    emit_i32(&b, 10); emit_i32(&b, 3); emit_op(&b, OP_I32_SUB);
    emit_op(&b, OP_I32_ADD);
    emit_u(&b, OP_CALL, 0);
    emit_op(&b, OP_RETURN);
    finalize_func_body(&cs, 0, &b);

    /* f2(n): driver */
    buf_init(&b, 128);
    emit_u(&b, OP_LOCAL_GET, 0);
    emit_u(&b, OP_GLOBAL_GET, 0);
    emit_u(&b, OP_GLOBAL_GET, 4);
    emit_u(&b, OP_CALL, 0);
    finalize_func_body(&cs, 0, &b);

    add_std_data(&ds, 8192, 64, seed);

    buf_section(out, SEC_TYPE, &ts);
    buf_section(out, SEC_FUNCTION, &fs);
    buf_section(out, SEC_MEMORY, &mem);
    buf_section(out, SEC_GLOBAL, &gs);
    buf_section(out, SEC_EXPORT, &ex);
    buf_section(out, SEC_CODE, &cs);
    buf_section(out, SEC_DATA, &ds);
}

/* =========================================================================
 * Module 4: Stream Cipher & Checksum Round Continuations
 * ========================================================================= */
static void build_mod_crypto_stream(uint32_t seed, ByteBuf *out) {
    write_header(out);
    ByteBuf ts, fs, mem, gs, ex, cs, ds;
    buf_init(&ts, 64); buf_init(&fs, 32); buf_init(&mem, 16);
    buf_init(&gs, 64); buf_init(&ex, 64); buf_init(&cs, 512); buf_init(&ds, 128);

    buf_uleb(&ts, 2);
    add_func_type(&ts, 4, 1); /* t0: (s0, s1, s2, rounds) -> out */
    add_func_type(&ts, 1, 1); /* t1: (n) -> hash */

    buf_uleb(&fs, 3);
    buf_uleb(&fs, 0); buf_uleb(&fs, 0); buf_uleb(&fs, 1);

    buf_uleb(&mem, 1); buf_push(&mem, 0x00); buf_uleb(&mem, 1);
    add_std_globals(&gs, 12288, 96, seed);

    buf_uleb(&ex, 1);
    emit_str(&ex, "run"); buf_push(&ex, 0); buf_uleb(&ex, 2);

    buf_uleb(&cs, 3);
    ByteBuf b;

    /* f0(s0, s1, s2, rounds): ARX quarter-round tail-calling f1 */
    buf_init(&b, 160);
    emit_u(&b, OP_LOCAL_GET, 3); emit_i32(&b, 0); emit_op(&b, OP_I32_LE_S);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_u(&b, OP_LOCAL_GET, 0); emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_I32_XOR);
      emit_u(&b, OP_LOCAL_GET, 2); emit_op(&b, OP_I32_ADD);
      emit_op(&b, OP_RETURN);
    emit_op(&b, OP_END);
    /* s0 += s1; s2 ^= s0 */
    emit_u(&b, OP_LOCAL_GET, 0); emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_I32_ADD);
    emit_u(&b, OP_LOCAL_TEE, 0);
    emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 5); emit_op(&b, OP_I32_SHL);
    emit_u(&b, OP_LOCAL_GET, 2); emit_u(&b, OP_LOCAL_GET, 0); emit_op(&b, OP_I32_XOR);
    emit_u(&b, OP_LOCAL_GET, 3); emit_i32(&b, 1); emit_op(&b, OP_I32_SUB);
    emit_u(&b, OP_CALL, 1);
    finalize_func_body(&cs, 0, &b);

    /* f1(s0, s1, s2, rounds): second half-round tail-calling f0 */
    buf_init(&b, 160);
    emit_u(&b, OP_LOCAL_GET, 0); emit_u(&b, OP_LOCAL_GET, 2); emit_op(&b, OP_I32_XOR);
    emit_u(&b, OP_LOCAL_GET, 1); emit_u(&b, OP_LOCAL_GET, 2); emit_op(&b, OP_I32_ADD);
    emit_u(&b, OP_LOCAL_GET, 2); emit_i32(&b, 3); emit_op(&b, OP_I32_SHR_U);
    emit_i32(&b, 13); emit_i32(&b, 17); emit_op(&b, OP_I32_ADD);
    emit_op(&b, OP_I32_XOR);
    emit_u(&b, OP_LOCAL_GET, 3); emit_i32(&b, 1); emit_op(&b, OP_I32_SUB);
    emit_u(&b, OP_CALL, 0);
    emit_op(&b, OP_RETURN);
    finalize_func_body(&cs, 0, &b);

    /* f2(n): runs memory-backed buffer mix + ARX rounds */
    buf_init(&b, 192);
    emit_i32(&b, 0); emit_u(&b, OP_LOCAL_SET, 1);
    emit_i32(&b, (int32_t)(seed + 11u)); emit_u(&b, OP_LOCAL_SET, 2);
    emit_block(&b, OP_BLOCK, VAL_VOID);
      emit_block(&b, OP_LOOP, VAL_VOID);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 16); emit_op(&b, OP_I32_GE_S);
        emit_u(&b, OP_BR_IF, 1);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 2); emit_op(&b, OP_I32_SHL);
        emit_u(&b, OP_LOCAL_GET, 2); emit_u(&b, OP_LOCAL_GET, 1); emit_op(&b, OP_I32_ADD);
        emit_mem(&b, OP_I32_STORE, 2, 0);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 2); emit_op(&b, OP_I32_SHL);
        emit_mem(&b, OP_I32_LOAD, 2, 0);
        emit_u(&b, OP_LOCAL_GET, 2); emit_op(&b, OP_I32_XOR);
        emit_u(&b, OP_LOCAL_SET, 2);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 1); emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_LOCAL_SET, 1);
        emit_u(&b, OP_BR, 0);
      emit_op(&b, OP_END);
    emit_op(&b, OP_END);
    emit_u(&b, OP_LOCAL_GET, 2);
    emit_i32(&b, (int32_t)(seed ^ 0x1234u));
    emit_u(&b, OP_GLOBAL_GET, 1);
    emit_u(&b, OP_LOCAL_GET, 0);
    emit_u(&b, OP_CALL, 0);
    finalize_func_body(&cs, 2, &b);

    add_std_data(&ds, 12288, 96, seed);

    buf_section(out, SEC_TYPE, &ts);
    buf_section(out, SEC_FUNCTION, &fs);
    buf_section(out, SEC_MEMORY, &mem);
    buf_section(out, SEC_GLOBAL, &gs);
    buf_section(out, SEC_EXPORT, &ex);
    buf_section(out, SEC_CODE, &cs);
    buf_section(out, SEC_DATA, &ds);
}

/* =========================================================================
 * Module 5: Graph Traversal Worklist with Nested Loops & Cold Guards
 * ========================================================================= */
static void build_mod_graph_bfs(uint32_t seed, ByteBuf *out) {
    write_header(out);
    ByteBuf ts, fs, mem, gs, ex, cs, ds;
    buf_init(&ts, 64); buf_init(&fs, 32); buf_init(&mem, 16);
    buf_init(&gs, 64); buf_init(&ex, 64); buf_init(&cs, 512); buf_init(&ds, 128);

    buf_uleb(&ts, 2);
    add_func_type(&ts, 3, 1); /* t0: (node, depth, visited_mask) -> hash */
    add_func_type(&ts, 1, 1); /* t1: (n) -> hash */

    buf_uleb(&fs, 2);
    buf_uleb(&fs, 0); buf_uleb(&fs, 1);

    buf_uleb(&mem, 1); buf_push(&mem, 0x00); buf_uleb(&mem, 1);
    add_std_globals(&gs, 16384, 128, seed);

    buf_uleb(&ex, 1);
    emit_str(&ex, "run"); buf_push(&ex, 0); buf_uleb(&ex, 1);

    buf_uleb(&cs, 2);
    ByteBuf b;

    /* f0(node, depth, mask): tail-recursive graph walk */
    buf_init(&b, 192);
    emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 0); emit_op(&b, OP_I32_LE_S);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_u(&b, OP_LOCAL_GET, 2); emit_u(&b, OP_LOCAL_GET, 0); emit_op(&b, OP_I32_ADD);
      emit_op(&b, OP_RETURN);
    emit_op(&b, OP_END);
    /* Check if bit already visited */
    emit_i32(&b, 1); emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 31); emit_op(&b, OP_I32_AND);
    emit_op(&b, OP_I32_SHL);
    emit_u(&b, OP_LOCAL_TEE, 3);
    emit_u(&b, OP_LOCAL_GET, 2); emit_op(&b, OP_I32_AND);
    emit_block(&b, OP_IF, VAL_VOID);
      emit_u(&b, OP_LOCAL_GET, 2); emit_op(&b, OP_RETURN);
    emit_op(&b, OP_END);
    /* Next node = (node * 5 + 3) & 31 */
    emit_u(&b, OP_LOCAL_GET, 0); emit_i32(&b, 5); emit_op(&b, OP_I32_MUL);
    emit_i32(&b, 3); emit_op(&b, OP_I32_ADD); emit_i32(&b, 31); emit_op(&b, OP_I32_AND);
    emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 1); emit_op(&b, OP_I32_SUB);
    emit_u(&b, OP_LOCAL_GET, 2); emit_u(&b, OP_LOCAL_GET, 3); emit_op(&b, OP_I32_OR);
    emit_u(&b, OP_CALL, 0);
    finalize_func_body(&cs, 1, &b);

    /* f1(n): nested loop running f0 from multiple roots */
    buf_init(&b, 192);
    emit_i32(&b, 0); emit_u(&b, OP_LOCAL_SET, 1); /* i */
    emit_i32(&b, (int32_t)(seed & 0xFFFFu)); emit_u(&b, OP_LOCAL_SET, 2); /* acc */
    emit_block(&b, OP_BLOCK, VAL_VOID);
      emit_block(&b, OP_LOOP, VAL_VOID);
        emit_u(&b, OP_LOCAL_GET, 1); emit_u(&b, OP_LOCAL_GET, 0); emit_op(&b, OP_I32_GE_S);
        emit_u(&b, OP_BR_IF, 1);
        emit_u(&b, OP_LOCAL_GET, 2);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 31); emit_op(&b, OP_I32_AND);
        emit_i32(&b, 12);
        emit_i32(&b, 0);
        emit_u(&b, OP_CALL, 0);
        emit_op(&b, OP_I32_XOR);
        emit_u(&b, OP_LOCAL_SET, 2);
        emit_u(&b, OP_LOCAL_GET, 1); emit_i32(&b, 1); emit_op(&b, OP_I32_ADD);
        emit_u(&b, OP_LOCAL_SET, 1);
        emit_u(&b, OP_BR, 0);
      emit_op(&b, OP_END);
    emit_op(&b, OP_END);
    emit_u(&b, OP_LOCAL_GET, 2);
    finalize_func_body(&cs, 2, &b);

    add_std_data(&ds, 16384, 128, seed);

    buf_section(out, SEC_TYPE, &ts);
    buf_section(out, SEC_FUNCTION, &fs);
    buf_section(out, SEC_MEMORY, &mem);
    buf_section(out, SEC_GLOBAL, &gs);
    buf_section(out, SEC_EXPORT, &ex);
    buf_section(out, SEC_CODE, &cs);
    buf_section(out, SEC_DATA, &ds);
}

void corpus_build_module(uint32_t mod_id, uint32_t variant_seed, ByteBuf *out) {
    buf_init(out, 1024);
    switch (mod_id % NUM_CORPUS_MODULES) {
        case 0: build_mod_recursive_dispatch(variant_seed, out); break;
        case 1: build_mod_sort_search(variant_seed, out); break;
        case 2: build_mod_bytecode_vm(variant_seed, out); break;
        case 3: build_mod_ast_eval(variant_seed, out); break;
        case 4: build_mod_crypto_stream(variant_seed, out); break;
        default: build_mod_graph_bfs(variant_seed, out); break;
    }
}
