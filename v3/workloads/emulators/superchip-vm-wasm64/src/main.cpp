#include "superchip.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

namespace {

constexpr uint16_t DATA_SPRITE_16X16 = 0x0500;
constexpr uint16_t DATA_BCD_BUF = 0x0540;
constexpr uint16_t SUB_MIX_REGS = 0x0400;

uint16_t emit16(SuperChipVM *vm, uint16_t addr, uint16_t op) {
    vm->ram[addr & 0x1FFFu] = uint8_t(op >> 8);
    vm->ram[(addr + 1) & 0x1FFFu] = uint8_t(op & 0xFFu);
    return uint16_t(addr + 2);
}

void loadSprite16x16(SuperChipVM *vm, uint16_t base) {
    for (uint16_t r = 0; r < 16; r++) {
        uint16_t pattern = (r == 0 || r == 15) ? 0xFFFFu :
            uint16_t(0x8001u | (0x3FFCu >> (r & 3)) | ((r & 1) ? 0x0FF0u : 0x03C0u));
        vm->ram[base + r * 2] = uint8_t(pattern >> 8);
        vm->ram[base + r * 2 + 1] = uint8_t(pattern & 0xFFu);
    }
}

void loadStage1Rom(SuperChipVM *vm) {
    loadSprite16x16(vm, DATA_SPRITE_16X16);
    uint16_t a = SuperChipVM::PROG_BASE;

    // 1. Lo-res mode check & font draw
    a = emit16(vm, a, 0x00FEu); // LO-RES
    a = emit16(vm, a, 0x00E0u); // CLS
    a = emit16(vm, a, 0x600Au); // V0 = 10
    a = emit16(vm, a, 0x6108u); // V1 = 8
    a = emit16(vm, a, 0xF029u); // I = font(V0='A')
    a = emit16(vm, a, 0xD015u); // DRW V0, V1, 5

    // 2. Switch to 128x64 hi-res mode
    a = emit16(vm, a, 0x00FFu); // HI-RES 128x64
    a = emit16(vm, a, 0x00E0u); // CLS

    // Draw 8x10 hi-res digits 0..5 across top
    a = emit16(vm, a, 0x6200u); // V2 = 0 (digit)
    a = emit16(vm, a, 0x6304u); // V3 = 4 (x)
    a = emit16(vm, a, 0x6404u); // V4 = 4 (y)
    uint16_t fontLoop = a;
    a = emit16(vm, a, 0xF230u); // I = hires font(V2)
    a = emit16(vm, a, 0xD34Au); // DRW V3, V4, 10
    a = emit16(vm, a, 0x730Cu); // V3 += 12
    a = emit16(vm, a, 0x7201u); // V2 += 1
    a = emit16(vm, a, 0x4206u); // SNE V2, 6
    a = emit16(vm, a, uint16_t(0x1000u | (a + 4)));
    a = emit16(vm, a, uint16_t(0x1000u | fontLoop));

    // 3. Draw overlapping 16x16 sprites (DXY0) to trigger collision count in VF
    a = emit16(vm, a, uint16_t(0xA000u | DATA_SPRITE_16X16));
    a = emit16(vm, a, 0x6520u); // V5 = 32
    a = emit16(vm, a, 0x6618u); // V6 = 24
    a = emit16(vm, a, 0xD560u); // DRW V5, V6, 0 (16x16)
    a = emit16(vm, a, 0x6524u); // V5 = 36 (overlapping)
    a = emit16(vm, a, 0x661Cu); // V6 = 28
    a = emit16(vm, a, 0xD560u); // DRW V5, V6, 0 (16x16 -> sets VF > 0)
    a = emit16(vm, a, 0x87F0u); // V7 = VF (collision row count)

    // 4. Exercise scrolling instructions (00FB, 00FC, 00C4)
    a = emit16(vm, a, 0x00FBu); // Scroll right 4
    a = emit16(vm, a, 0x00FBu); // Scroll right 4
    a = emit16(vm, a, 0x00FCu); // Scroll left 4
    a = emit16(vm, a, 0x00C4u); // Scroll down 4

    // 5. Call subroutine to mix V0..V6, store BCD, save V0..V7 to RPL flags
    a = emit16(vm, a, uint16_t(0x2000u | SUB_MIX_REGS));
    a = emit16(vm, a, 0xF775u); // Store V0..V7 into persistent RPL flags
    a = emit16(vm, a, 0x00FDu); // EXIT

    // Subroutine at 0x0400
    uint16_t s = SUB_MIX_REGS;
    s = emit16(vm, s, 0x60A5u); // V0 = 0xA5
    s = emit16(vm, s, 0x613Cu); // V1 = 0x3C
    s = emit16(vm, s, 0x8014u); // ADD V0, V1
    s = emit16(vm, s, 0x8073u); // XOR V0, V7
    s = emit16(vm, s, 0xC2FFu); // RND V2, 0xFF
    s = emit16(vm, s, 0x8206u); // SHR V2
    s = emit16(vm, s, 0x832Eu); // SHL V3
    s = emit16(vm, s, uint16_t(0xA000u | DATA_BCD_BUF));
    s = emit16(vm, s, 0xF033u); // BCD V0 -> [I..I+2]
    s = emit16(vm, s, 0xF265u); // LD V0..V2, [I]
    s = emit16(vm, s, 0x00EEu); // RET
}

void loadStage2Rom(SuperChipVM *vm) {
    loadSprite16x16(vm, DATA_SPRITE_16X16);
    uint16_t a = SuperChipVM::PROG_BASE;

    a = emit16(vm, a, 0x00FFu); // HI-RES 128x64
    a = emit16(vm, a, 0x00E0u); // CLS
    a = emit16(vm, a, 0xF785u); // Restore V0..V7 from persistent RPL flags!

    // Draw 4x 16x16 sprites positioned using restored RPL values, scrolling each frame
    a = emit16(vm, a, 0x6804u); // V8 = loop counter 4
    a = emit16(vm, a, uint16_t(0xA000u | DATA_SPRITE_16X16));
    uint16_t animLoop = a;
    a = emit16(vm, a, 0xD010u); // DRW V0, V1, 0 (16x16)
    a = emit16(vm, a, 0x700Cu); // V0 += 12
    a = emit16(vm, a, 0x7105u); // V1 += 5
    a = emit16(vm, a, 0x00FBu); // Scroll right 4
    a = emit16(vm, a, 0x00C2u); // Scroll down 2
    a = emit16(vm, a, 0x78FFu); // V8 -= 1
    a = emit16(vm, a, 0x3800u); // SE V8, 0
    a = emit16(vm, a, uint16_t(0x1000u | animLoop));

    // Store V0..V7 into RAM at 0x0600 and exit
    a = emit16(vm, a, 0xA600u);
    a = emit16(vm, a, 0xF755u);
    a = emit16(vm, a, 0x00FDu); // EXIT
}

uint64_t fnv64(uint64_t h, uint64_t v) {
    return (h ^ v) * 1099511628211ULL;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    SuperChipVM *vm = new SuperChipVM();
    uint64_t h = 14695981039346656037ULL;

    for (uint32_t run = 0; run < 2; run++) {
        uint32_t seed = 0xCAFEBABEu ^ (run * 0x9E3779B9u);
        vm->coldReset(seed);
        loadStage1Rom(vm);
        vm->keys[run & 0xFu] = 1;

        while (vm->cycles < 5000 && !vm->halted) {
            vm->step();
            if ((vm->cycles & 7u) == 0) vm->tickTimers();
        }
        if (!vm->halted || !vm->hires || vm->collisions == 0) {
            delete vm;
            return 0xDEAD0001ULL + run;
        }
        for (size_t i = 0; i < SuperChipVM::FB_SIZE; i += 8) {
            uint64_t packed = 0;
            for (size_t b = 0; b < 8; b++) {
                packed |= uint64_t(vm->fb[i + b] & 1u) << b;
            }
            h = fnv64(h, packed);
        }

        // Warm reset: RPL flags MUST survive!
        uint8_t savedRpl7 = vm->rpl[7];
        vm->warmReset(seed ^ 0x12345678u);
        if (vm->rpl[7] != savedRpl7 || savedRpl7 == 0) {
            delete vm;
            return 0xDEAD0010ULL + run;
        }

        loadStage2Rom(vm);
        while (vm->cycles < 5000 && !vm->halted) {
            vm->step();
            if ((vm->cycles & 7u) == 0) vm->tickTimers();
        }
        if (!vm->halted) {
            delete vm;
            return 0xDEAD0020ULL + run;
        }

        for (size_t i = 0; i < 8; i++) h = fnv64(h, vm->rpl[i]);
        for (size_t i = 0; i < 16; i++) h = fnv64(h, vm->v[i]);
        for (size_t i = 0; i < SuperChipVM::FB_SIZE; i += 8) {
            uint64_t packed = 0;
            for (size_t b = 0; b < 8; b++) {
                packed |= uint64_t(vm->fb[i + b] & 1u) << b;
            }
            h = fnv64(h, packed);
        }
        h = fnv64(h, vm->cycles);
        h = fnv64(h, vm->collisions);
    }

    delete vm;
    return h;
}
