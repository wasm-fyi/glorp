#pragma once
#include <stdint.h>
#include <stddef.h>

namespace rv32 {

static constexpr uint32_t RAM_SIZE = 1024u * 1024u; // 1MB flat RAM
static constexpr uint32_t RAM_MASK = RAM_SIZE - 1u;

struct Bus {
    uint8_t* ram = nullptr;
    uint32_t load_count = 0;
    uint32_t store_count = 0;

    void init();
    void reset();

    uint8_t  load8(uint32_t addr);
    uint16_t load16(uint32_t addr);
    uint32_t load32(uint32_t addr);

    void store8(uint32_t addr, uint8_t val);
    void store16(uint32_t addr, uint16_t val);
    void store32(uint32_t addr, uint32_t val);

    uint64_t digest_ram() const;
};

} // namespace rv32
