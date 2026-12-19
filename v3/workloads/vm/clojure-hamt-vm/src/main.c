#include "clj_vm.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint32_t benchmark(void) {
    glorp_heap_reset();

    CljProgramCase cases[8];
    uint32_t n = clj_get_programs(cases, 8);

    CljBuilder b;
    b.cap = 1024;
    b.code = (CljInsn *)glorp_malloc(sizeof(CljInsn) * b.cap);

    uint64_t acc = 0x434C4F4A555245ULL;
    uint32_t fail = 0;

    for (uint32_t i = 0; i < n; i++) {
        if (clj_compile_sexpr(cases[i].sexpr, &b) != 0) {
            fail |= (1u << i);
            continue;
        }
        int64_t res = hamt_vm_exec(b.code, (int32_t)b.len);
        if (cases[i].has_expected && res != cases[i].expected) {
            fail |= (1u << (i + 8));
        }
        uint64_t pkt[2] = { (uint64_t)res, (uint64_t)b.len };
        acc = XXH64(pkt, sizeof(pkt), acc ^ (uint64_t)i);
    }

    int64_t snap_res = hamt_gc_snapshot_suite(260);
    if (snap_res == -99) {
        fail |= (1u << 16);
    }
    acc = XXH64(&snap_res, sizeof(snap_res), acc ^ 0x534E4150ULL);

    if (fail != 0) {
        return 0xBAD00000u | fail;
    }
    return (uint32_t)(acc ^ (acc >> 32));
}
