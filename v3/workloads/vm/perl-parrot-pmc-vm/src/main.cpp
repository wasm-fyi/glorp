#include "parrot.hpp"
#include "xxhash.h"

extern "C" void glorp_heap_reset(void);

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t acc = 0x517cc1b727220a95ULL;
    PirProgram prog;

    for (int32_t round = 0; round < 16; round++) {
        for (int32_t pid = 0; pid < 4; pid++) {
            build_pir_program(pid, static_cast<uint32_t>(round * 83 + pid * 17 + 5), prog);
            uint64_t buf[2];
            buf[0] = run_pir_program(prog);
            buf[1] = static_cast<uint64_t>(round * 29 + pid);
            acc = XXH64(buf, sizeof(buf), acc);
        }
    }
    return acc;
}
