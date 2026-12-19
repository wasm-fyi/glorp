#include "zmachine.hpp"
#include "story_builder.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *story_img = static_cast<uint8_t *>(glorp_malloc(4096u));
    ZMachine *vm = static_cast<ZMachine *>(glorp_malloc(sizeof(ZMachine)));

    uint64_t acc = glorp_fnv1a64_init();

    for (uint32_t round = 0; round < 4u; round++) {
        uint16_t seed = static_cast<uint16_t>(0x1357u + round * 0x249u);
        uint32_t img_len = build_z5_story_image(story_img, 4096u, seed);

        vm->reset(story_img, img_len, 0x9E3779B9u ^ (round * 0x85EBCA6Bu));
        ZDecodedOp probe{};
        ZDecodeRet first_op = vm->decode_at(vm->pc, &probe);
        acc = glorp_fnv1a64_u64(acc, (uint64_t(first_op.next_pc) << 32) | first_op.packed_meta);
        uint32_t op_digest = vm->run(20000u);

        if (vm->status != ZRunStatus::HALTED) {
            return 0xDEAD0001ULL + round;
        }
        if (vm->out_len == 0u) {
            return 0xDEAD0010ULL + round;
        }

        // Hash dynamic RAM [0..static_base), Z-string output buffer, and execution digest via xxHash64
        uint64_t h_ram = XXH64(vm->mem, vm->static_base, 0x517cc1b727220a95ULL + round);
        uint64_t h_out = XXH64(vm->out_buf, vm->out_len, op_digest);
        acc = glorp_fnv1a64_u64(acc, h_ram);
        acc = glorp_fnv1a64_u64(acc, h_out);
        acc = glorp_fnv1a64_u64(acc, uint64_t(vm->steps));
        acc = glorp_fnv1a64_u64(acc, uint64_t(vm->read_var(17)));
    }

    return acc;
}
