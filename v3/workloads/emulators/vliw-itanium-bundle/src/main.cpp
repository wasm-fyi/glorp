#include "epic.hpp"
#include "bundle.hpp"
#include "exec.hpp"

#include "glorp_shim.h"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    auto* code = static_cast<epic::Bundle*>(glorp_malloc(sizeof(epic::Bundle) * epic::MAX_BUNDLES));
    auto* mem  = static_cast<uint8_t*>(glorp_malloc(epic::MEM_SIZE));
    auto* cpu  = static_cast<epic::Cpu*>(glorp_malloc(sizeof(epic::Cpu)));
    if (!code || !mem || !cpu) __builtin_trap();

    for (uint32_t i = 0; i < epic::MEM_SIZE; i++) mem[i] = 0;
    const uint32_t num_bundles = epic::build_guest_workload(code, mem);

    epic::cpu_init(*cpu, code, num_bundles, mem);
    epic::cpu_run(*cpu, 50000u);

    // Strict architectural invariants proving predicated if-conversion, NaT speculation, and ALAT ran
    if (!cpu->halted || cpu->faulted ||
        cpu->nat_propagations == 0 ||
        cpu->nat_recoveries != 8 ||
        cpu->alat_inserts != 24 ||
        cpu->alat_invalidations != 12 ||
        cpu->alat_recoveries != 12 ||
        cpu->slots_squashed == 0) {
        __builtin_trap();
    }

    XXH64_state_t state;
    XXH64_reset(&state, 0x1A645017A110ULL);

    XXH64_update(&state, cpu->gr, sizeof(cpu->gr));
    XXH64_update(&state, cpu->nat, sizeof(cpu->nat));
    XXH64_update(&state, &cpu->pr, sizeof(cpu->pr));
    XXH64_update(&state, mem + 0x4000u, 256u);

    const uint64_t telemetry[9] = {
        cpu->bundles_executed,
        cpu->slots_executed,
        cpu->slots_squashed,
        cpu->stops_hit,
        cpu->nat_propagations,
        cpu->nat_recoveries,
        cpu->alat_inserts,
        cpu->alat_invalidations,
        cpu->alat_recoveries,
    };
    XXH64_update(&state, telemetry, sizeof(telemetry));

    return XXH64_digest(&state);
}
