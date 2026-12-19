#include "fiber.hpp"
#include "glorp_shim.h"

namespace coro {

static constexpr uint32_t FRAME_MAGIC = 0xF2A3E501u;

static inline uint32_t align16(uint32_t x) {
    return (x + 15u) & ~15u;
}

bool ShadowStack::init(uint32_t bytes) {
    uint8_t *mem = static_cast<uint8_t *>(glorp_malloc(bytes));
    if (!mem) return false;
    base = mem;
    capacity = bytes;
    // Reserve bottom 16 bytes and top 16 bytes for canary guards
    sp = 16u;
    top_frame_off = UINT32_MAX;
    high_water = 16u;
    frames_pushed = 0;
    frames_popped = 0;

    uint64_t *bot_guard = reinterpret_cast<uint64_t *>(base);
    uint64_t *top_guard = reinterpret_cast<uint64_t *>(base + capacity - 16);
    bot_guard[0] = STACK_CANARY;
    bot_guard[1] = STACK_CANARY ^ 0xA5A5A5A55A5A5A5AULL;
    top_guard[0] = STACK_CANARY;
    top_guard[1] = STACK_CANARY ^ 0x5A5A5A5AA5A5A5A5ULL;
    return true;
}

bool ShadowStack::check_canaries() const {
    if (!base) return false;
    const uint64_t *bot_guard = reinterpret_cast<const uint64_t *>(base);
    const uint64_t *top_guard = reinterpret_cast<const uint64_t *>(base + capacity - 16);
    if (bot_guard[0] != STACK_CANARY) return false;
    if (bot_guard[1] != (STACK_CANARY ^ 0xA5A5A5A55A5A5A5AULL)) return false;
    if (top_guard[0] != STACK_CANARY) return false;
    if (top_guard[1] != (STACK_CANARY ^ 0x5A5A5A5AA5A5A5A5ULL)) return false;
    if (sp < 16u || sp > capacity - 16u) return false;
    return true;
}

void *ShadowStack::push_frame(uint32_t payload_bytes, FrameStepFn fn) {
    uint32_t hdr_sz = align16(sizeof(ShadowFrameHeader));
    uint32_t pay_sz = align16(payload_bytes);
    uint32_t total = hdr_sz + pay_sz;
    if (sp + total > capacity - 16u) {
        return nullptr;
    }

    uint32_t frame_off = sp;
    ShadowFrameHeader *hdr = reinterpret_cast<ShadowFrameHeader *>(base + frame_off);
    hdr->step_fn = fn;
    hdr->prev_offset = top_frame_off;
    hdr->frame_size = total;
    hdr->pc = 0;
    hdr->magic = FRAME_MAGIC;

    void *payload = base + frame_off + hdr_sz;
    uint8_t *p = static_cast<uint8_t *>(payload);
    for (uint32_t i = 0; i < pay_sz; ++i) {
        p[i] = 0;
    }

    top_frame_off = frame_off;
    sp += total;
    if (sp > high_water) {
        high_water = sp;
    }
    frames_pushed += 1;
    return payload;
}

void ShadowStack::pop_frame() {
    if (top_frame_off == UINT32_MAX) return;
    ShadowFrameHeader *hdr = reinterpret_cast<ShadowFrameHeader *>(base + top_frame_off);
    if (hdr->magic != FRAME_MAGIC) return;
    uint32_t prev = hdr->prev_offset;
    sp = top_frame_off;
    top_frame_off = prev;
    frames_popped += 1;
}

ShadowFrameHeader *ShadowStack::current_header() {
    if (top_frame_off == UINT32_MAX) return nullptr;
    return reinterpret_cast<ShadowFrameHeader *>(base + top_frame_off);
}

void *ShadowStack::current_payload() {
    if (top_frame_off == UINT32_MAX) return nullptr;
    return base + top_frame_off + align16(sizeof(ShadowFrameHeader));
}

} // namespace coro
