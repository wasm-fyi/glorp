#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"

void bt_init(void);
void bt_set_bb(int32_t slot, int32_t ival, float fval);
int32_t bt_get_bb_i(int32_t slot);
float bt_get_bb_f(int32_t slot);
int32_t bt_tick(int32_t tick_id);
int64_t bt_get_stats(int32_t which);

typedef struct {
    int32_t tick_id;
    int32_t status;
    int32_t delivered;
    int32_t backoffs;
    int32_t battery_q;
} TickTrace;

uint64_t benchmark(void) {
    glorp_heap_reset();
    bt_init();

    const int32_t num_ticks = 64;
    TickTrace *trace = (TickTrace *)glorp_malloc(sizeof(TickTrace) * (size_t)num_ticks);

    for (int32_t t = 1; t <= num_ticks; t++) {
        /* Simulated robotics sensor telemetry evolving over mission */
        float bat = bt_get_bb_f(0) - 2.6f;
        if (bat < 0.0f) bat = 0.0f;
        int32_t obs = ((t % 11 == 4) || (t % 11 == 5) || (t % 11 == 6)) ? 1 : 0;
        int32_t grip_fault = (t == 29) ? 1 : 0;

        bt_set_bb(0, 0, bat);
        bt_set_bb(1, obs, 0.0f);
        bt_set_bb(3, grip_fault, 0.0f);

        int32_t st = bt_tick(t);

        trace[t - 1].tick_id = t;
        trace[t - 1].status = st;
        trace[t - 1].delivered = bt_get_bb_i(4);
        trace[t - 1].backoffs = bt_get_bb_i(5);
        trace[t - 1].battery_q = (int32_t)(bt_get_bb_f(0) * 100.0f);
    }

    uint64_t trace_hash = XXH64(trace, sizeof(TickTrace) * (size_t)num_ticks, 0x9e3779b97f4a7c15ULL);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, trace_hash);
    h = glorp_fnv1a64_u64(h, (uint64_t)bt_get_stats(0));
    h = glorp_fnv1a64_u64(h, (uint64_t)bt_get_stats(1));
    h = glorp_fnv1a64_u64(h, (uint64_t)bt_get_stats(2));
    h = glorp_fnv1a64_u64(h, (uint64_t)bt_get_bb_i(4));
    h = glorp_fnv1a64_u64(h, (uint64_t)bt_get_bb_i(5));
    return h;
}
