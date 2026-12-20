#include "superchip.hpp"

namespace {

constexpr uint8_t LORES_FONT[80] = {
    0xF0, 0x90, 0x90, 0x90, 0xF0, // 0
    0x20, 0x60, 0x20, 0x20, 0x70, // 1
    0xF0, 0x10, 0xF0, 0x80, 0xF0, // 2
    0xF0, 0x10, 0xF0, 0x10, 0xF0, // 3
    0x90, 0x90, 0xF0, 0x10, 0x10, // 4
    0xF0, 0x80, 0xF0, 0x10, 0xF0, // 5
    0xF0, 0x80, 0xF0, 0x90, 0xF0, // 6
    0xF0, 0x10, 0x20, 0x40, 0x40, // 7
    0xF0, 0x90, 0xF0, 0x90, 0xF0, // 8
    0xF0, 0x90, 0xF0, 0x10, 0xF0, // 9
    0xF0, 0x90, 0xF0, 0x90, 0x90, // A
    0xE0, 0x90, 0xE0, 0x90, 0xE0, // B
    0xF0, 0x80, 0x80, 0x80, 0xF0, // C
    0xE0, 0x90, 0x90, 0x90, 0xE0, // D
    0xF0, 0x80, 0xF0, 0x80, 0xF0, // E
    0xF0, 0x80, 0xF0, 0x80, 0x80  // F
};

constexpr uint8_t HIRES_FONT[160] = {
    0x7C, 0xC6, 0xCE, 0xD6, 0xE6, 0xC6, 0x7C, 0x00, 0x00, 0x00, // 0
    0x18, 0x38, 0x78, 0x18, 0x18, 0x18, 0x7E, 0x00, 0x00, 0x00, // 1
    0x7C, 0xC6, 0x06, 0x1C, 0x70, 0xC0, 0xFE, 0x00, 0x00, 0x00, // 2
    0x7C, 0xC6, 0x06, 0x3C, 0x06, 0xC6, 0x7C, 0x00, 0x00, 0x00, // 3
    0x0C, 0x1C, 0x3C, 0x6C, 0xFE, 0x0C, 0x0C, 0x00, 0x00, 0x00, // 4
    0xFE, 0xC0, 0xFC, 0x06, 0x06, 0xC6, 0x7C, 0x00, 0x00, 0x00, // 5
    0x3C, 0x60, 0xC0, 0xFC, 0xC6, 0xC6, 0x7C, 0x00, 0x00, 0x00, // 6
    0xFE, 0x06, 0x0C, 0x18, 0x30, 0x30, 0x30, 0x00, 0x00, 0x00, // 7
    0x7C, 0xC6, 0xC6, 0x7C, 0xC6, 0xC6, 0x7C, 0x00, 0x00, 0x00, // 8
    0x7C, 0xC6, 0xC6, 0x7E, 0x06, 0x0C, 0x78, 0x00, 0x00, 0x00, // 9
    0x38, 0x6C, 0xC6, 0xC6, 0xFE, 0xC6, 0xC6, 0x00, 0x00, 0x00, // A
    0xFC, 0xC6, 0xC6, 0xFC, 0xC6, 0xC6, 0xFC, 0x00, 0x00, 0x00, // B
    0x7C, 0xC6, 0xC0, 0xC0, 0xC0, 0xC6, 0x7C, 0x00, 0x00, 0x00, // C
    0xF8, 0xCC, 0xC6, 0xC6, 0xC6, 0xCC, 0xF8, 0x00, 0x00, 0x00, // D
    0xFE, 0xC0, 0xC0, 0xFC, 0xC0, 0xC0, 0xFE, 0x00, 0x00, 0x00, // E
    0xFE, 0xC0, 0xC0, 0xFC, 0xC0, 0xC0, 0xC0, 0x00, 0x00, 0x00  // F
};

} // namespace

void SuperChipVM::coldReset(uint32_t seed) {
    for (size_t i = 0; i < 8; i++) rpl[i] = 0;
    warmReset(seed);
}

void SuperChipVM::warmReset(uint32_t seed) {
    for (size_t i = 0; i < RAM_SIZE; i++) ram[i] = 0;
    for (size_t i = 0; i < 16; i++) {
        v[i] = 0;
        stack[i] = 0;
        keys[i] = 0;
    }
    clearScreen();
    loadFonts();
    pc = PROG_BASE;
    reg_i = 0;
    sp = 0;
    dt = 0;
    st = 0;
    hires = false;
    halted = false;
    rng = seed ? seed : 0x13579BDFu;
    cycles = 0;
    collisions = 0;
}

void SuperChipVM::loadFonts() {
    for (size_t i = 0; i < 80; i++) ram[i] = LORES_FONT[i];
    for (size_t i = 0; i < 160; i++) ram[0x050 + i] = HIRES_FONT[i];
}

void SuperChipVM::clearScreen() {
    for (size_t i = 0; i < FB_SIZE; i++) fb[i] = 0;
}

void SuperChipVM::scrollDown(uint8_t n) {
    if (n == 0) return;
    size_t shift = hires ? size_t(n) : size_t(n) * 2;
    if (shift >= FB_H) {
        clearScreen();
        return;
    }
    for (size_t y = FB_H; y-- > shift;) {
        for (size_t x = 0; x < FB_W; x++) {
            fb[y * FB_W + x] = fb[(y - shift) * FB_W + x];
        }
    }
    for (size_t y = 0; y < shift; y++) {
        for (size_t x = 0; x < FB_W; x++) {
            fb[y * FB_W + x] = 0;
        }
    }
}

void SuperChipVM::scrollRight4() {
    size_t shift = hires ? 4 : 8;
    for (size_t y = 0; y < FB_H; y++) {
        for (size_t x = FB_W; x-- > shift;) {
            fb[y * FB_W + x] = fb[y * FB_W + (x - shift)];
        }
        for (size_t x = 0; x < shift; x++) {
            fb[y * FB_W + x] = 0;
        }
    }
}

void SuperChipVM::scrollLeft4() {
    size_t shift = hires ? 4 : 8;
    for (size_t y = 0; y < FB_H; y++) {
        for (size_t x = 0; x < FB_W - shift; x++) {
            fb[y * FB_W + x] = fb[y * FB_W + x + shift];
        }
        for (size_t x = FB_W - shift; x < FB_W; x++) {
            fb[y * FB_W + x] = 0;
        }
    }
}

uint8_t SuperChipVM::nextRngByte() {
    uint32_t x = rng;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    rng = x;
    return uint8_t(x & 0xFFu);
}

void SuperChipVM::drawSprite(uint8_t vx, uint8_t vy, uint8_t n) {
    v[0xF] = 0;
    if (hires) {
        uint8_t x0 = vx & 127u;
        uint8_t y0 = vy & 63u;
        if (n == 0) {
            // 16x16 hi-res sprite (32 bytes)
            for (uint8_t row = 0; row < 16; row++) {
                uint8_t py = y0 + row;
                if (py >= 64) break;
                uint16_t addr = uint16_t((reg_i + row * 2) & 0x1FFFu);
                uint16_t bits = (uint16_t(ram[addr]) << 8) | uint16_t(ram[(addr + 1) & 0x1FFFu]);
                bool rowHit = false;
                for (uint8_t col = 0; col < 16; col++) {
                    if ((bits & (0x8000u >> col)) == 0) continue;
                    uint8_t px = x0 + col;
                    if (px >= 128) break;
                    size_t idx = size_t(py) * FB_W + px;
                    if (fb[idx] != 0) {
                        rowHit = true;
                        collisions++;
                    }
                    fb[idx] ^= 1;
                }
                if (rowHit) v[0xF]++;
            }
        } else {
            for (uint8_t row = 0; row < n; row++) {
                uint8_t py = y0 + row;
                if (py >= 64) break;
                uint8_t bits = ram[(reg_i + row) & 0x1FFFu];
                bool rowHit = false;
                for (uint8_t col = 0; col < 8; col++) {
                    if ((bits & (0x80u >> col)) == 0) continue;
                    uint8_t px = x0 + col;
                    if (px >= 128) break;
                    size_t idx = size_t(py) * FB_W + px;
                    if (fb[idx] != 0) {
                        rowHit = true;
                        collisions++;
                    }
                    fb[idx] ^= 1;
                }
                if (rowHit) v[0xF]++;
            }
        }
    } else {
        // Lo-res 64x32 scaled 2x2 onto 128x64 bitplane
        uint8_t x0 = vx & 63u;
        uint8_t y0 = vy & 31u;
        uint8_t rows = (n == 0) ? 16 : n;
        for (uint8_t row = 0; row < rows; row++) {
            uint8_t py = y0 + row;
            if (py >= 32) break;
            uint8_t bits = ram[(reg_i + row) & 0x1FFFu];
            for (uint8_t col = 0; col < 8; col++) {
                if ((bits & (0x80u >> col)) == 0) continue;
                uint8_t px = x0 + col;
                if (px >= 64) break;
                size_t bx = size_t(px) * 2;
                size_t by = size_t(py) * 2;
                size_t i00 = by * FB_W + bx;
                if (fb[i00] != 0) {
                    v[0xF] = 1;
                    collisions++;
                }
                fb[i00] ^= 1;
                fb[i00 + 1] ^= 1;
                fb[i00 + FB_W] ^= 1;
                fb[i00 + FB_W + 1] ^= 1;
            }
        }
    }
}

void SuperChipVM::tickTimers() {
    if (dt > 0) dt--;
    if (st > 0) st--;
}

bool SuperChipVM::step() {
    if (halted) return false;

    uint16_t op = (uint16_t(ram[pc & 0x1FFFu]) << 8) | uint16_t(ram[(pc + 1) & 0x1FFFu]);
    pc = uint16_t((pc + 2) & 0x1FFFu);
    cycles++;

    uint8_t hi = uint8_t((op >> 12) & 0xF);
    uint8_t x = uint8_t((op >> 8) & 0xF);
    uint8_t y = uint8_t((op >> 4) & 0xF);
    uint8_t n = uint8_t(op & 0xF);
    uint8_t nn = uint8_t(op & 0xFF);
    uint16_t nnn = uint16_t(op & 0x0FFF);

    switch (hi) {
    case 0x0:
        if ((op & 0xFFF0u) == 0x00C0u) {
            scrollDown(n);
        } else if (op == 0x00E0u) {
            clearScreen();
        } else if (op == 0x00EEu) {
            if (sp > 0) pc = stack[--sp];
        } else if (op == 0x00FBu) {
            scrollRight4();
        } else if (op == 0x00FCu) {
            scrollLeft4();
        } else if (op == 0x00FDu) {
            halted = true;
        } else if (op == 0x00FEu) {
            hires = false;
        } else if (op == 0x00FFu) {
            hires = true;
        }
        break;
    case 0x1:
        pc = nnn;
        break;
    case 0x2:
        if (sp < 16) stack[sp++] = pc;
        pc = nnn;
        break;
    case 0x3:
        if (v[x] == nn) pc += 2;
        break;
    case 0x4:
        if (v[x] != nn) pc += 2;
        break;
    case 0x5:
        if (n == 0 && v[x] == v[y]) pc += 2;
        break;
    case 0x6:
        v[x] = nn;
        break;
    case 0x7:
        v[x] = uint8_t(v[x] + nn);
        break;
    case 0x8:
        switch (n) {
        case 0x0: v[x] = v[y]; break;
        case 0x1: v[x] |= v[y]; break;
        case 0x2: v[x] &= v[y]; break;
        case 0x3: v[x] ^= v[y]; break;
        case 0x4: {
            uint16_t s = uint16_t(v[x]) + uint16_t(v[y]);
            v[x] = uint8_t(s & 0xFFu);
            v[0xF] = (s > 0xFFu) ? 1 : 0;
            break;
        }
        case 0x5: {
            uint8_t borrow = (v[x] >= v[y]) ? 1 : 0;
            v[x] = uint8_t(v[x] - v[y]);
            v[0xF] = borrow;
            break;
        }
        case 0x6: {
            uint8_t lsb = v[x] & 1u;
            v[x] >>= 1;
            v[0xF] = lsb;
            break;
        }
        case 0x7: {
            uint8_t borrow = (v[y] >= v[x]) ? 1 : 0;
            v[x] = uint8_t(v[y] - v[x]);
            v[0xF] = borrow;
            break;
        }
        case 0xE: {
            uint8_t msb = (v[x] >> 7) & 1u;
            v[x] <<= 1;
            v[0xF] = msb;
            break;
        }
        default: break;
        }
        break;
    case 0x9:
        if (n == 0 && v[x] != v[y]) pc += 2;
        break;
    case 0xA:
        reg_i = nnn;
        break;
    case 0xB:
        pc = uint16_t((nnn + v[x]) & 0x1FFFu);
        break;
    case 0xC:
        v[x] = nextRngByte() & nn;
        break;
    case 0xD:
        drawSprite(v[x], v[y], n);
        break;
    case 0xE:
        if (nn == 0x9Eu) {
            if (keys[v[x] & 0xFu] != 0) pc += 2;
        } else if (nn == 0xA1u) {
            if (keys[v[x] & 0xFu] == 0) pc += 2;
        }
        break;
    case 0xF:
        switch (nn) {
        case 0x07: v[x] = dt; break;
        case 0x0A: {
            bool found = false;
            for (uint8_t k = 0; k < 16; k++) {
                if (keys[k] != 0) {
                    v[x] = k;
                    found = true;
                    break;
                }
            }
            if (!found) pc -= 2;
            break;
        }
        case 0x15: dt = v[x]; break;
        case 0x18: st = v[x]; break;
        case 0x1E: reg_i = uint16_t((reg_i + v[x]) & 0x1FFFu); break;
        case 0x29: reg_i = uint16_t((v[x] & 0xFu) * 5u); break;
        case 0x30: reg_i = uint16_t(0x050u + (v[x] & 0xFu) * 10u); break;
        case 0x33: {
            uint8_t val = v[x];
            ram[reg_i & 0x1FFFu] = val / 100u;
            ram[(reg_i + 1) & 0x1FFFu] = (val / 10u) % 10u;
            ram[(reg_i + 2) & 0x1FFFu] = val % 10u;
            break;
        }
        case 0x55:
            for (uint8_t idx = 0; idx <= x; idx++) {
                ram[(reg_i + idx) & 0x1FFFu] = v[idx];
            }
            break;
        case 0x65:
            for (uint8_t idx = 0; idx <= x; idx++) {
                v[idx] = ram[(reg_i + idx) & 0x1FFFu];
            }
            break;
        case 0x75:
            for (uint8_t idx = 0; idx <= (x & 7u); idx++) {
                rpl[idx] = v[idx];
            }
            break;
        case 0x85:
            for (uint8_t idx = 0; idx <= (x & 7u); idx++) {
                v[idx] = rpl[idx];
            }
            break;
        default: break;
        }
        break;
    }
    return true;
}
