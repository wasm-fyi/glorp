#include "exn_ir.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static HLNode *mk_node(HLKind k, int32_t i0, int32_t i1, HLNode *a, HLNode *b) {
    HLNode *n = (HLNode *)glorp_calloc(1, sizeof(HLNode));
    n->kind = k;
    n->imm0 = i0;
    n->imm1 = i1;
    n->a = a;
    n->b = b;
    return n;
}

static HLNode *mk_seq(HLNode *a, HLNode *b) { return mk_node(HL_SEQ, 0, 0, a, b); }
static HLNode *mk_add(int32_t v) { return mk_node(HL_ADD_ACC, v, 0, NULL, NULL); }
static HLNode *mk_throw(ExnTagKind tag, int32_t payload) { return mk_node(HL_THROW, tag, payload, NULL, NULL); }

static HLNode *build_test_program(int variant) {
    /* Case 0: Nested try/catch/finally with rethrow via catch_ref -> throw_ref */
    if (variant == 0) {
        HLNode *inner_try = mk_node(HL_TRY, 0, 0,
            mk_seq(mk_add(10), mk_throw(TAG_BOUNDS, 77)),
            NULL);
        inner_try->catches[0] = (HLCatch){TAG_BOUNDS, 1 /* rethrow via exnref */, mk_add(5)};
        inner_try->num_catches = 1;
        inner_try->finally_blk = mk_add(100);

        HLNode *outer_try = mk_node(HL_TRY, 0, 0,
            mk_seq(mk_add(3), inner_try),
            NULL);
        outer_try->catches[0] = (HLCatch){TAG_BOUNDS, 0, mk_add(200)};
        outer_try->num_catches = 1;
        outer_try->finally_blk = mk_add(1000);
        return outer_try;
    }

    /* Case 1: Unhandled TAG_DIV0 propagating through inner finally cleanup to outer catch_all */
    if (variant == 1) {
        HLNode *inner = mk_node(HL_TRY, 0, 0,
            mk_seq(mk_add(21), mk_throw(TAG_DIV0, 55)),
            NULL);
        inner->catches[0] = (HLCatch){TAG_IO, 0, mk_add(9)};
        inner->num_catches = 1;
        inner->finally_blk = mk_add(33);

        HLNode *outer = mk_node(HL_TRY, 0, 0, inner, NULL);
        outer->catches[0] = (HLCatch){TAG_IO, 0, mk_add(1)};
        outer->catches[1] = (HLCatch){TAG_ALL, 0, mk_add(444)};
        outer->num_catches = 2;
        outer->finally_blk = mk_add(7);
        return outer;
    }

    /* Case 2: Multi-tag dispatch (IO -> handled, no throw on normal path, nested finally) */
    if (variant == 2) {
        HLNode *normal = mk_node(HL_TRY, 0, 0, mk_add(42), NULL);
        normal->catches[0] = (HLCatch){TAG_USER, 0, mk_add(999)};
        normal->num_catches = 1;
        normal->finally_blk = mk_add(8);

        HLNode *io_try = mk_node(HL_TRY, 0, 0,
            mk_seq(normal, mk_throw(TAG_IO, 314)),
            NULL);
        io_try->catches[0] = (HLCatch){TAG_BOUNDS, 0, mk_add(11)};
        io_try->catches[1] = (HLCatch){TAG_IO, 0, mk_add(64)};
        io_try->num_catches = 2;
        io_try->finally_blk = mk_add(16);
        return io_try;
    }

    /* Case 3: Deep 3-level nested try/finally cascade */
    HLNode *l3 = mk_node(HL_TRY, 0, 0, mk_throw(TAG_USER, 123), NULL);
    l3->finally_blk = mk_add(30);
    HLNode *l2 = mk_node(HL_TRY, 0, 0, mk_seq(mk_add(5), l3), NULL);
    l2->catches[0] = (HLCatch){TAG_USER, 1, mk_add(20)};
    l2->num_catches = 1;
    l2->finally_blk = mk_add(40);
    HLNode *l1 = mk_node(HL_TRY, 0, 0, l2, NULL);
    l1->catches[0] = (HLCatch){TAG_USER, 0, mk_add(50)};
    l1->num_catches = 1;
    l1->finally_blk = mk_add(60);
    return l1;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t acc = 0x517cc1b727220a95ULL;
    LoweredProgram *prog = NULL;

    for (int round = 0; round < 32; round++) {
        glorp_heap_reset();
        prog = (LoweredProgram *)glorp_calloc(1, sizeof(LoweredProgram));

        for (int v = 0; v < 4; v++) {
            HLNode *ir = build_test_program(v);
            lower_hl_program(ir, prog);

            /* Top-level range is only the root instruction(s) emitted before pads */
            int top_len = prog->num_pads > 0 ? 1 : prog->num_insns;
            eh_mem_reset();
            int32_t res = eh_exec_lowered(prog->insns, top_len, prog->pads, prog->num_pads);
            int32_t eh_dig = eh_trace_digest();

            uint64_t wasm_hash = XXH64(prog->wasm_bytes, (size_t)prog->wasm_len, (uint64_t)v);
            uint32_t words[4] = {(uint32_t)res, (uint32_t)eh_dig, (uint32_t)prog->num_insns, (uint32_t)prog->num_pads};
            acc = XXH64(words, sizeof(words), acc ^ wasm_hash ^ (uint64_t)(round * 131 + v));
        }
    }
    return acc;
}
