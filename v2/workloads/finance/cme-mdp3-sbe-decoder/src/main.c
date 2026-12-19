#include "sbe_wire.h"
#include "mdp3_templates.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    const size_t stream_cap = 524288u;
    uint8_t *stream = (uint8_t *)glorp_malloc(stream_cap);
    MarketFeedState *st = (MarketFeedState *)glorp_malloc(sizeof(MarketFeedState));
    mdp3_state_init(st);

    size_t total_bytes = mdp3_generate_packet_stream(stream, stream_cap, 0x9E3779B97F4A7C15ULL, 1200u);

    size_t off = 0;
    while (off + 4u <= total_bytes) {
        uint32_t pkt_len = sbe_u32(stream + off);
        off += 4u;
        if (off + pkt_len > total_bytes) break;
        if (mdp3_decode_packet(st, stream + off, pkt_len) != 0) {
            return 0xDEAD0001ULL;
        }
        off += pkt_len;
    }

    if (st->decode_errors != 0u || st->seq_gaps != 0u || st->count != 8u) {
        return 0xDEAD0002ULL;
    }

    return (uint64_t)XXH64(st, sizeof(*st), 0x243F6A8885A308D3ULL);
}
