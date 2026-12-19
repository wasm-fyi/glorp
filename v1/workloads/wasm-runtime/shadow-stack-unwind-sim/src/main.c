#include "glorp_shim.h"
#include "shadow_stack.h"
#include "vm.h"

static ShadowRuntime g_rt;

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint32_t err = verify_unwind_kats(&g_rt);
    if (err != 0) return (uint64_t)err;

    uint64_t h = g_rt.cleanup_trace_hash;
    glorp_heap_reset();

    uint64_t sim = run_deep_unwind_workload(&g_rt);
    if ((sim >> 16) == 0xDEADULL) return sim;

    h ^= sim;
    h *= 1099511628211ULL;
    return h;
}
