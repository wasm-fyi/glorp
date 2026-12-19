#include "rtnetlink.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *stream_buf = (uint8_t *)glorp_malloc(32768u);
    net_state_t *st = (net_state_t *)glorp_calloc(1u, sizeof(net_state_t));
    st->diff_digest = 14695981039346656037ULL;

    uint64_t acc = glorp_fnv1a64_init();
    for (uint32_t epoch = 0; epoch < 6; epoch++) {
        memset(st, 0, sizeof(net_state_t));
        st->diff_digest = 14695981039346656037ULL;
        for (uint32_t b = 0; b < 4; b++) {
            size_t len = build_rtnetlink_batch(stream_buf, 32768u, b, epoch);
            uint64_t d = parse_rtnetlink_stream(st, stream_buf, len);
            acc = glorp_fnv1a64_u64(acc, d);
        }
        uint32_t active_routes = 0;
        for (int i = 0; i < MAX_ROUTES; i++) {
            if (st->routes[i].active) active_routes++;
        }
        acc = glorp_fnv1a64_u64(acc, st->msgs_parsed);
        acc = glorp_fnv1a64_u64(acc, st->attrs_visited);
        acc = glorp_fnv1a64_u64(acc, st->nested_depth_max);
        acc = glorp_fnv1a64_u64(acc, st->diff_count);
        acc = glorp_fnv1a64_u64(acc, active_routes);
    }
    return acc;
}
