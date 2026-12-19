#include "hbm2.hpp"

namespace hbm2 {

void generate_trace(MemReq *trace, uint32_t count) {
    uint64_t rng = 0xD1B54A32D192ED03ULL;
    uint32_t cur_cycle = 0;

    for (uint32_t i = 0; i < count; i++) {
        uint64_t v = glorp_splitmix64(&rng);
        uint32_t phase = (i >> 9) & 3u;
        uint64_t addr = 0;
        bool is_write = false;

        if (phase == 0) {
            // Streaming sequential burst across channels with high row-hit rate
            addr = ((uint64_t)i * 64u) ^ ((v & 3u) << 6);
            is_write = ((i & 7u) == 5u);
        } else if (phase == 1) {
            // Strided matrix transpose causing bank-group and row conflicts
            uint32_t row = (i & 31u);
            uint32_t bank = (i >> 2) & 15u;
            uint32_t ch = (i >> 6) & 7u;
            addr = ((uint64_t)row << 15) | ((uint64_t)bank << 9) | ((uint64_t)ch << 6);
            is_write = ((i & 3u) == 0u);
        } else if (phase == 2) {
            // Burst writeback phase triggering write-queue watermark drains & turnarounds
            uint32_t ch = (i + (uint32_t)(v & 1u)) & 7u;
            uint32_t bank = (uint32_t)((v >> 4) & 15u);
            uint32_t row = (uint32_t)((v >> 8) & 15u);
            addr = ((uint64_t)row << 15) | ((uint64_t)bank << 9) | ((uint64_t)ch << 6);
            is_write = ((i % 5u) != 0u);
        } else {
            // Mixed pointer-chase read-heavy phase
            addr = (v & 0xFFFFFC0ULL);
            is_write = ((v & 15u) == 0u);
        }

        if ((i & 3u) == 0u) cur_cycle++;
        trace[i] = MemReq{
            .addr = addr,
            .arrival_cycle = cur_cycle,
            .row = (uint16_t)((addr >> 15) & 0x3FFFu),
            .channel = (uint8_t)((addr >> 6) & 7u),
            .bank = (uint8_t)((addr >> 9) & 15u),
            .col = (uint8_t)((addr >> 3) & 0x3Fu),
            .is_write = is_write,
            .valid = true
        };
    }
}

} // namespace hbm2
