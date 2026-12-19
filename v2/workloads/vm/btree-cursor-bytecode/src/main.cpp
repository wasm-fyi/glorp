#include "cursor_vm.hpp"
#include "glorp_shim.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    BTreePage* backing = static_cast<BTreePage*>(
        glorp_malloc(sizeof(BTreePage) * MAX_STORAGE_PAGES)
    );
    if (!backing) return 0xDEAD0001ULL;

    BTreeEngine* tree = static_cast<BTreeEngine*>(glorp_malloc(sizeof(BTreeEngine)));
    CursorVM* vm = static_cast<CursorVM*>(glorp_malloc(sizeof(CursorVM)));
    if (!tree || !vm) return 0xDEAD0002ULL;

    tree->init(backing);
    vm->init(tree);

    // Program 1: Insert 2,400 scrambled records forcing multiple 4KB leaf & interior splits
    // r0 = i, r1 = limit (2400), r2 = key, r3 = seed
    const CursorInstr prog_build[] = {
        {CursorOp::OP_LOAD_IMM,   0, 0, 0, 0},       // 0: r0 = 0
        {CursorOp::OP_LOAD_IMM,   1, 0, 0, 2400},    // 1: r1 = 2400
        {CursorOp::OP_LOAD_IMM,   3, 0, 0, 1001},    // 2: r3 = 1001
        // loop:
        {CursorOp::OP_LOAD_IMM,   2, 0, 0, 0},       // 3: r2 = 0
        {CursorOp::OP_ADD_REG,    2, 0, 0, 0},       // 4: r2 = i
        // key = ((i * 7919) % 10000) * 10 + (i & 7) -> deterministic pseudo-random order
        // Instead compute key directly via stride arithmetic in VM: r2 = r3
        {CursorOp::OP_LOAD_IMM,   2, 0, 0, 0},       // 5
        {CursorOp::OP_ADD_REG,    2, 3, 0, 0},       // 6: r2 = r3
        {CursorOp::OP_INSERT_LEAF,2, 0, 0, 48},      // 7: insert(key=r2, seed=r0, len=48)
        {CursorOp::OP_ADD_IMM,    3, 0, 0, 73},      // 8: r3 += 73
        {CursorOp::OP_ADD_IMM,    0, 0, 0, 1},       // 9: i++
        {CursorOp::OP_JMP_LT,     0, 1, 0, 3},       // 10: if i < 2400 goto 3
        {CursorOp::OP_HALT,       0, 0, 0, 0},       // 11
    };
    vm->run(prog_build, sizeof(prog_build) / sizeof(prog_build[0]));

    // Interleave out-of-order inserts + updates + deletes directly to create holes & trigger compaction/splits
    uint64_t rng = 0x517cc1b727220a95ULL;
    uint8_t valbuf[64];
    for (int i = 0; i < 900; ++i) {
        uint64_t r = glorp_splitmix64(&rng);
        int32_t k = static_cast<int32_t>((r % 180000ULL));
        uint16_t vlen = static_cast<uint16_t>(16 + (r >> 32) % 48);
        for (uint16_t b = 0; b < vlen; ++b) valbuf[b] = static_cast<uint8_t>((r >> (b & 7)) ^ b);
        tree->insert(k, valbuf, vlen);
        if ((i & 3) == 0) {
            int32_t del_k = 1001 + (i * 73);
            tree->remove(del_k);
        }
    }

    uint32_t leaf_keys = 0;
    if (!tree->verify_invariants(&leaf_keys)) return 0xDEAD0003ULL;
    if (tree->height < 2 || tree->splits_performed < 10) return 0xDEAD0004ULL;

    // Program 2: Cursor SEEK_GE + forward NEXT scan across [20000 .. 60000]
    const CursorInstr prog_range[] = {
        {CursorOp::OP_LOAD_IMM,   0, 0, 0, 20000},   // 0: r0 = start_key
        {CursorOp::OP_LOAD_IMM,   1, 0, 0, 60000},   // 1: r1 = end_key
        {CursorOp::OP_SEEK_GE,    0, 0, 2, 0},       // 2: cur0.seek_ge(r0) -> r2
        {CursorOp::OP_JMP_IF_ZERO,2, 0, 0, 11},      // 3 -> halt
        {CursorOp::OP_READ_KEY,   0, 3, 0, 0},       // 4: r3 = cur0.key
        {CursorOp::OP_JMP_LT,     1, 3, 0, 11},      // 5: if 60000 < key goto halt
        {CursorOp::OP_READ_HASH,  0, 4, 0, 0},       // 6: r4 = xxhash64(val)
        {CursorOp::OP_ACCUM_HASH, 3, 0, 0, 0},       // 7
        {CursorOp::OP_ACCUM_HASH, 4, 0, 0, 0},       // 8
        {CursorOp::OP_NEXT,       0, 0, 2, 0},       // 9
        {CursorOp::OP_JMP_LT,     5, 2, 0, 4},       // 10: r5 == 0 < r2(1) -> loop to 4!
        {CursorOp::OP_HALT,       0, 0, 0, 0},       // 11
    };
    vm->run(prog_range, sizeof(prog_range) / sizeof(prog_range[0]));

    // Program 3: Point-lookup probes + backward cursor walk
    const CursorInstr prog_probe[] = {
        {CursorOp::OP_LOAD_IMM,   0, 0, 0, 0},       // 0: i = 0
        {CursorOp::OP_LOAD_IMM,   1, 0, 0, 400},     // 1: limit = 400
        {CursorOp::OP_LOAD_IMM,   6, 0, 0, 1001},    // 2: probe key
        {CursorOp::OP_SEEK_EQ,    1, 6, 2, 0},       // 3: cur1.seek_eq(r6) -> r2
        {CursorOp::OP_ACCUM_HASH, 2, 0, 0, 0},       // 4
        {CursorOp::OP_JMP_IF_ZERO,2, 0, 0, 9},       // 5
        {CursorOp::OP_READ_HASH,  1, 4, 0, 0},       // 6
        {CursorOp::OP_ACCUM_HASH, 4, 0, 0, 0},       // 7
        {CursorOp::OP_PREV,       1, 0, 7, 0},       // 8: step prev
        {CursorOp::OP_READ_KEY,   1, 8, 0, 0},       // 9
        {CursorOp::OP_ACCUM_HASH, 8, 0, 0, 0},       // 10
        {CursorOp::OP_ADD_IMM,    6, 0, 0, 219},     // 11
        {CursorOp::OP_ADD_IMM,    0, 0, 0, 1},       // 12
        {CursorOp::OP_JMP_LT,     0, 1, 0, 3},       // 13
        {CursorOp::OP_HALT,       0, 0, 0, 0},       // 14
    };
    vm->run(prog_probe, sizeof(prog_probe) / sizeof(prog_probe[0]));

    uint64_t h = vm->checksum;
    h = glorp_fnv1a64_u64(h, leaf_keys);
    h = glorp_fnv1a64_u64(h, tree->height);
    h = glorp_fnv1a64_u64(h, tree->splits_performed);
    h = glorp_fnv1a64_u64(h, tree->simd_seeks);
    h = glorp_fnv1a64_u64(h, tree->inserts);
    h = glorp_fnv1a64_u64(h, tree->deletes);
    h = glorp_fnv1a64_u64(h, vm->ops_executed);
    return h;
}
