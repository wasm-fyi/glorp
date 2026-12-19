#include "picalc.hpp"
#include "xxhash.h"

extern "C" void glorp_heap_reset(void);

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t acc = 0x9e3779b97f4a7c15ULL;

    for (int32_t round = 0; round < 20; round++) {
        for (int32_t nid = 0; nid < 4; nid++) {
            uint64_t buf[2];
            buf[0] = run_pi_network(nid, static_cast<uint32_t>(round * 73 + nid * 19 + 3));
            buf[1] = static_cast<uint64_t>(round * 37 + nid);
            acc = XXH64(buf, sizeof(buf), acc);
        }
    }
    return acc;
}
