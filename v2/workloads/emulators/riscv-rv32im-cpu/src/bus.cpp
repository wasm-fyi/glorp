#include "bus.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>

namespace rv32 {

void Bus::init() {
    if (!ram) {
        ram = static_cast<uint8_t*>(glorp_malloc(RAM_SIZE));
    }
    reset();
}

void Bus::reset() {
    if (ram) {
        __builtin_memset(ram, 0, RAM_SIZE);
    }
    load_count = 0;
    store_count = 0;
}

uint8_t Bus::load8(uint32_t addr) {
    load_count++;
    return ram[addr & RAM_MASK];
}

uint16_t Bus::load16(uint32_t addr) {
    load_count++;
    uint32_t a = addr & RAM_MASK;
    uint16_t b0 = ram[a];
    uint16_t b1 = ram[(a + 1u) & RAM_MASK];
    return static_cast<uint16_t>(b0 | (b1 << 8));
}

uint32_t Bus::load32(uint32_t addr) {
    load_count++;
    uint32_t a = addr & RAM_MASK;
    if (a <= RAM_SIZE - 4u) {
        return static_cast<uint32_t>(ram[a]) |
               (static_cast<uint32_t>(ram[a + 1u]) << 8) |
               (static_cast<uint32_t>(ram[a + 2u]) << 16) |
               (static_cast<uint32_t>(ram[a + 3u]) << 24);
    }
    return static_cast<uint32_t>(ram[a]) |
           (static_cast<uint32_t>(ram[(a + 1u) & RAM_MASK]) << 8) |
           (static_cast<uint32_t>(ram[(a + 2u) & RAM_MASK]) << 16) |
           (static_cast<uint32_t>(ram[(a + 3u) & RAM_MASK]) << 24);
}

void Bus::store8(uint32_t addr, uint8_t val) {
    store_count++;
    ram[addr & RAM_MASK] = val;
}

void Bus::store16(uint32_t addr, uint16_t val) {
    store_count++;
    uint32_t a = addr & RAM_MASK;
    ram[a] = static_cast<uint8_t>(val & 0xFFu);
    ram[(a + 1u) & RAM_MASK] = static_cast<uint8_t>((val >> 8) & 0xFFu);
}

void Bus::store32(uint32_t addr, uint32_t val) {
    store_count++;
    uint32_t a = addr & RAM_MASK;
    if (a <= RAM_SIZE - 4u) {
        ram[a] = static_cast<uint8_t>(val & 0xFFu);
        ram[a + 1u] = static_cast<uint8_t>((val >> 8) & 0xFFu);
        ram[a + 2u] = static_cast<uint8_t>((val >> 16) & 0xFFu);
        ram[a + 3u] = static_cast<uint8_t>((val >> 24) & 0xFFu);
    } else {
        ram[a] = static_cast<uint8_t>(val & 0xFFu);
        ram[(a + 1u) & RAM_MASK] = static_cast<uint8_t>((val >> 8) & 0xFFu);
        ram[(a + 2u) & RAM_MASK] = static_cast<uint8_t>((val >> 16) & 0xFFu);
        ram[(a + 3u) & RAM_MASK] = static_cast<uint8_t>((val >> 24) & 0xFFu);
    }
}

uint64_t Bus::digest_ram() const {
    if (!ram) return 0;
    // Combine XXH64 over active lower 128KB with SIMD fold over entire 1MB RAM
    uint64_t xxh = XXH64(ram, 131072u, 0x9E3779B97F4A7C15ULL);
    v128_t acc = wasm_i64x2_splat(static_cast<int64_t>(xxh));
    for (uint32_t off = 0; off < RAM_SIZE; off += 16u) {
        v128_t v = wasm_v128_load(ram + off);
        acc = wasm_i64x2_add(wasm_v128_xor(acc, v), wasm_i64x2_shl(v, 3));
    }
    uint64_t lo = static_cast<uint64_t>(wasm_i64x2_extract_lane(acc, 0));
    uint64_t hi = static_cast<uint64_t>(wasm_i64x2_extract_lane(acc, 1));
    return xxh ^ lo ^ (hi * 0x100000001b3ULL);
}

} // namespace rv32
