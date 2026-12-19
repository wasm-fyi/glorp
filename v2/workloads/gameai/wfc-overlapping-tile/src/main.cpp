#include "wfc.hpp"
#include "glorp_shim.h"
#include <stddef.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

// 12x12 exemplar 1: Archipelago (0=deep water, 1=sand, 2=grass, 3=forest)
static const uint8_t kArchipelago[12 * 12] = {
    0,0,0,0,0,0,0,0,0,0,0,0,
    0,0,1,1,1,0,0,0,1,1,0,0,
    0,1,2,2,2,1,0,1,2,2,1,0,
    0,1,2,3,2,1,0,1,2,3,1,0,
    0,1,2,2,2,1,1,1,2,2,1,0,
    0,0,1,1,2,2,2,2,2,1,0,0,
    0,0,0,1,2,3,3,2,1,0,0,0,
    0,0,1,1,2,2,2,1,1,0,0,0,
    0,1,2,2,1,1,1,0,0,1,1,0,
    0,1,2,1,0,0,0,0,1,2,1,0,
    0,0,1,0,0,0,0,0,0,1,0,0,
    0,0,0,0,0,0,0,0,0,0,0,0
};

// 12x12 exemplar 2: Dungeon Rooms & Corridors (0=void, 1=wall, 2=floor, 3=pillar)
static const uint8_t kDungeon[12 * 12] = {
    0,0,0,0,0,0,0,0,0,0,0,0,
    0,1,1,1,1,1,0,1,1,1,1,0,
    0,1,2,2,2,1,0,1,2,2,1,0,
    0,1,2,3,2,1,1,1,2,2,1,0,
    0,1,2,2,2,2,2,2,2,2,1,0,
    0,1,1,2,1,1,1,1,2,1,1,0,
    0,0,1,2,1,0,0,1,2,1,0,0,
    0,1,1,2,1,1,0,1,2,1,1,0,
    0,1,2,2,2,1,1,1,2,3,1,0,
    0,1,2,2,2,2,2,2,2,2,1,0,
    0,1,1,1,1,1,1,1,1,1,1,0,
    0,0,0,0,0,0,0,0,0,0,0,0
};

// 12x12 exemplar 3: Circuit Board Traces (0=substrate, 1=trace, 2=via, 3=chip_pad)
static const uint8_t kCircuit[12 * 12] = {
    0,0,0,0,0,0,0,0,0,0,0,0,
    0,2,1,1,1,2,0,3,3,3,0,0,
    0,0,0,0,0,1,0,3,2,3,1,0,
    0,3,3,0,0,1,0,3,3,3,1,0,
    0,3,3,1,1,2,1,1,1,0,1,0,
    0,0,0,0,0,0,0,0,1,0,2,0,
    0,2,1,1,1,1,2,0,1,0,0,0,
    0,1,0,0,0,0,1,1,2,1,2,0,
    0,1,0,3,3,0,0,0,0,0,1,0,
    0,2,1,3,3,1,1,1,2,1,1,0,
    0,0,0,0,0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0,0,0,0,0
};

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    uint64_t acc = glorp_fnv1a64_init();
    const uint8_t *exemplars[3] = {kArchipelago, kDungeon, kCircuit};
    const uint64_t seeds[3] = {
        0x5746434152434831ULL,
        0x57464344554E4732ULL,
        0x5746434349524333ULL
    };

    for (int i = 0; i < 3; i++) {
        wfc::OverlappingModel model;
        wfc::build_model_from_exemplar(exemplars[i], 12, 12, true, (i != 2), model);
        wfc::WfcSolver solver(model);
        bool ok = solver.solve(seeds[i], 64);
        if (!ok) return 0xBAD0000000000000ULL | static_cast<uint64_t>(i);
        acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(model.num_patterns));
        acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(solver.attempts_used()));
        acc = glorp_fnv1a64_u64(acc, solver.hash_output(seeds[i] ^ 0xA5A5A5A5ULL));
    }

    return acc;
}
