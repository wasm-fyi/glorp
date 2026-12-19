#include "mpquic.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    mp_conn_t *conn = (mp_conn_t *)glorp_malloc(sizeof(mp_conn_t));
    mp_conn_init(conn);

    uint64_t rng = 0x517cc1b727220a95ULL;
    uint64_t now_us = 10000ULL;
    uint32_t total_sched = 0;

    for (uint32_t tick = 0; tick < 1600u; tick++) {
        if (tick == 450u) {
            conn->paths[0].state = PATH_DEGRADED;
        } else if (tick == 680u) {
            conn->paths[0].state = PATH_ACTIVE;
        }
        total_sched += mp_schedule_tick(conn, now_us, &rng, tick);
        now_us += 1000ULL;
    }

    uint64_t acc = conn->digest;
    acc = glorp_fnv1a64_u64(acc, total_sched);
    acc = glorp_fnv1a64_u64(acc, conn->rebal_moves);
    acc = glorp_fnv1a64_u64(acc, conn->dup_sends);
    acc = glorp_fnv1a64_u64(acc, conn->total_rx_bytes);
    for (int i = 0; i < MP_NUM_PATHS; i++) {
        acc = glorp_fnv1a64_u64(acc, conn->paths[i].delivered_bytes);
        acc = glorp_fnv1a64_u64(acc, conn->paths[i].pkt_lost);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)conn->paths[i].srtt_us);
    }
    for (int s = 0; s < MP_NUM_STREAMS; s++) {
        acc = glorp_fnv1a64_u64(acc, conn->streams[s].rx_contig_off);
        acc = glorp_fnv1a64_u64(acc, conn->streams[s].hol_stall_us);
    }
    return acc;
}
