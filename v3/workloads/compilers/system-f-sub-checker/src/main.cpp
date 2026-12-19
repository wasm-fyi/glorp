#include "fsub_ast.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" uint32_t benchmark(void) {
    glorp_heap_reset();

    fsub::Arena arena;
    constexpr uint32_t MAX_CASES = 56;
    fsub::ProgramCase* cases = static_cast<fsub::ProgramCase*>(glorp_malloc(sizeof(fsub::ProgramCase) * MAX_CASES));
    uint32_t n_cases = fsub::build_fsub_suite(arena, cases, MAX_CASES);

    constexpr uint32_t BUF_CAP = 4096;
    int32_t* ser_buf = static_cast<int32_t*>(glorp_malloc(sizeof(int32_t) * BUF_CAP));

    uint64_t acc = fsub::verify_fsub_reference(cases, n_cases);
    uint32_t mismatch_flags = 0;

    for (uint32_t i = 0; i < n_cases; i++) {
        uint32_t words = fsub::serialize_case(cases[i], ser_buf, BUF_CAP);
        uint32_t ptr = static_cast<uint32_t>(reinterpret_cast<uintptr_t>(ser_buf));

        // Run both Kernel F_<: (mode=0) and Full F_<: (mode=1) over immutable WasmGC ASTs
        uint64_t r_kernel = gc_eval_fsub_program(ptr, cases[i].n_sub, 0);
        uint64_t r_full   = gc_eval_fsub_program(ptr, cases[i].n_sub, 1);

        bool k_ok = (r_kernel >> 63) != 0;
        bool f_ok = (r_full   >> 63) != 0;

        if (k_ok != cases[i].expect_well_typed_kernel) mismatch_flags |= (1u << 0);
        if (f_ok != cases[i].expect_well_typed_full)   mismatch_flags |= (1u << 1);

        uint64_t pkt[3] = {r_kernel, r_full, static_cast<uint64_t>(words)};
        acc ^= XXH64(pkt, sizeof(pkt), acc ^ static_cast<uint64_t>(i));
    }

    if (mismatch_flags != 0) {
        return 0xBAD00000u | mismatch_flags;
    }
    return static_cast<uint32_t>(acc ^ (acc >> 32));
}
