#include "michelson.h"
#include "xxhash.h"

void glorp_heap_reset(void);

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t acc = 0x9e3779b97f4a7c15ULL;

    for (int32_t round = 0; round < 16; round++) {
        for (int32_t cid = 0; cid < 4; cid++) {
            uint64_t buf[2];
            buf[0] = mich_run_contract(cid, (uint32_t)(round * 97 + cid * 19 + 11));
            buf[1] = (uint64_t)(round * 31 + cid);
            acc = XXH64(buf, sizeof(buf), acc);
        }
    }
    return acc;
}
