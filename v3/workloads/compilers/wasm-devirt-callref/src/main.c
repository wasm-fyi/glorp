#include "devirt.h"
#include "glorp_shim.h"
#include "xxhash.h"

extern uint32_t benchmark(void) {
    glorp_heap_reset();

    DevirtProgram* prog = (DevirtProgram*)glorp_calloc(1, sizeof(DevirtProgram));
    DispatchSite* sites = (DispatchSite*)glorp_calloc(128u, sizeof(DispatchSite));

    uint64_t acc = 0x243f6a8885a308d3ULL;
    for (uint32_t round = 0; round < 24u; round++) {
        build_devirt_program(prog, 0x9e3779b97f4a7c15ULL ^ (uint64_t)round * 0xbf58476d1ce4e5b9ULL);
        uint32_t info = run_devirt_pass(prog, sites, 128u);
        uint32_t n_sites = info >> 8;

        uint32_t rt_hash = rt_exec_devirt_sites((uint32_t)(uintptr_t)sites, n_sites);
        uint64_t ir_hash = XXH64(prog->insns, sizeof(IrInsn) * prog->n_insns, acc);

        uint32_t pkt[4] = {prog->devirt_count, prog->poly_count, info, rt_hash};
        acc ^= XXH64(pkt, sizeof(pkt), ir_hash);
    }

    return (uint32_t)(acc ^ (acc >> 32));
}
