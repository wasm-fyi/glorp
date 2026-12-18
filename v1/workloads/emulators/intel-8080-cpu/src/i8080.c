#include "i8080.h"

static uint8_t parity_byte(uint8_t v) {
    v ^= v >> 4;
    v ^= v >> 2;
    v ^= v >> 1;
    return (v & 1u) == 0u ? I8080_FLAG_P : 0u;
}

static inline uint8_t norm_flags(uint8_t f) {
    return (uint8_t)((f & 0xD5u) | 0x02u);
}

static inline uint16_t get_hl(const I8080 *c) { return ((uint16_t)c->h << 8) | c->l; }
static inline uint16_t get_bc(const I8080 *c) { return ((uint16_t)c->b << 8) | c->c; }
static inline uint16_t get_de(const I8080 *c) { return ((uint16_t)c->d << 8) | c->e; }

static inline void set_hl(I8080 *c, uint16_t v) { c->h = (uint8_t)(v >> 8); c->l = (uint8_t)v; }
static inline void set_bc(I8080 *c, uint16_t v) { c->b = (uint8_t)(v >> 8); c->c = (uint8_t)v; }
static inline void set_de(I8080 *c, uint16_t v) { c->d = (uint8_t)(v >> 8); c->e = (uint8_t)v; }

static inline uint8_t fetch8(I8080 *c) { return c->mem[c->pc++]; }
static inline uint16_t fetch16(I8080 *c) {
    uint8_t lo = fetch8(c);
    uint8_t hi = fetch8(c);
    return (uint16_t)lo | ((uint16_t)hi << 8);
}

static inline void push16(I8080 *c, uint16_t v) {
    c->mem[--c->sp] = (uint8_t)(v >> 8);
    c->mem[--c->sp] = (uint8_t)(v & 0xFFu);
}

static inline uint16_t pop16(I8080 *c) {
    uint8_t lo = c->mem[c->sp++];
    uint8_t hi = c->mem[c->sp++];
    return (uint16_t)lo | ((uint16_t)hi << 8);
}

static void set_szp(I8080 *c, uint8_t val) {
    uint8_t f = c->f & (uint8_t)~(I8080_FLAG_S | I8080_FLAG_Z | I8080_FLAG_P);
    if (val == 0) f |= I8080_FLAG_Z;
    if (val & 0x80u) f |= I8080_FLAG_S;
    f |= parity_byte(val);
    c->f = norm_flags(f);
}

static void alu_add(I8080 *c, uint8_t val, bool cy) {
    uint16_t carry = (cy && (c->f & I8080_FLAG_CY)) ? 1u : 0u;
    uint16_t res = (uint16_t)c->a + (uint16_t)val + carry;
    uint8_t f = 0x02u;
    if ((res & 0xFFu) == 0) f |= I8080_FLAG_Z;
    if (res & 0x80u) f |= I8080_FLAG_S;
    if (res > 0xFFu) f |= I8080_FLAG_CY;
    if (((c->a & 0x0Fu) + (val & 0x0Fu) + carry) > 0x0Fu) f |= I8080_FLAG_AC;
    f |= parity_byte((uint8_t)res);
    c->a = (uint8_t)res;
    c->f = norm_flags(f);
}

static void alu_sub(I8080 *c, uint8_t val, bool cy) {
    uint16_t borrow = (cy && (c->f & I8080_FLAG_CY)) ? 1u : 0u;
    uint16_t res = (uint16_t)c->a - (uint16_t)val - borrow;
    uint8_t f = 0x02u;
    if ((res & 0xFFu) == 0) f |= I8080_FLAG_Z;
    if (res & 0x80u) f |= I8080_FLAG_S;
    if (res & 0x100u) f |= I8080_FLAG_CY;
    // Intel 8080 AC on subtraction: set if no half-borrow
    if (((c->a & 0x0Fu) + ((~val) & 0x0Fu) + (borrow ? 0u : 1u)) > 0x0Fu) f |= I8080_FLAG_AC;
    f |= parity_byte((uint8_t)res);
    c->a = (uint8_t)res;
    c->f = norm_flags(f);
}

static void alu_cmp(I8080 *c, uint8_t val) {
    uint8_t saved = c->a;
    alu_sub(c, val, false);
    c->a = saved;
}

static void alu_ana(I8080 *c, uint8_t val) {
    // On 8080, ANA sets AC = ((A | val) & 0x08) != 0 and clears CY
    uint8_t ac = ((c->a | val) & 0x08u) ? I8080_FLAG_AC : 0u;
    c->a &= val;
    c->f = norm_flags(ac);
    set_szp(c, c->a);
}

static void alu_xra(I8080 *c, uint8_t val) {
    c->a ^= val;
    c->f = norm_flags(0);
    set_szp(c, c->a);
}

static void alu_ora(I8080 *c, uint8_t val) {
    c->a |= val;
    c->f = norm_flags(0);
    set_szp(c, c->a);
}

static uint8_t get_r(const I8080 *c, uint8_t idx) {
    switch (idx & 7u) {
        case 0: return c->b;
        case 1: return c->c;
        case 2: return c->d;
        case 3: return c->e;
        case 4: return c->h;
        case 5: return c->l;
        case 6: return c->mem[get_hl(c)];
        default: return c->a;
    }
}

static void set_r(I8080 *c, uint8_t idx, uint8_t v) {
    switch (idx & 7u) {
        case 0: c->b = v; break;
        case 1: c->c = v; break;
        case 2: c->d = v; break;
        case 3: c->e = v; break;
        case 4: c->h = v; break;
        case 5: c->l = v; break;
        case 6: c->mem[get_hl(c)] = v; break;
        default: c->a = v; break;
    }
}

static bool cond_ok(const I8080 *c, uint8_t cc) {
    switch (cc & 7u) {
        case 0: return (c->f & I8080_FLAG_Z) == 0;  // NZ
        case 1: return (c->f & I8080_FLAG_Z) != 0;  // Z
        case 2: return (c->f & I8080_FLAG_CY) == 0; // NC
        case 3: return (c->f & I8080_FLAG_CY) != 0; // C
        case 4: return (c->f & I8080_FLAG_P) == 0;  // PO
        case 5: return (c->f & I8080_FLAG_P) != 0;  // PE
        case 6: return (c->f & I8080_FLAG_S) == 0;  // P (plus)
        default: return (c->f & I8080_FLAG_S) != 0; // M (minus)
    }
}

static uint8_t io_in(I8080 *c, uint8_t port) {
    switch (port) {
        case 0x00: // UART status: bit0 RX ready, bit1 TX ready
            return (c->uart_rx_idx < 64) ? 0x03u : 0x02u;
        case 0x01: // UART RX
            if (c->uart_rx_idx < 64) return c->uart_rx[c->uart_rx_idx++];
            return 0;
        case 0x02: // CRC-8 accumulator
            return c->crc8_acc;
        case 0x03: // Timer counter low
            return (uint8_t)(c->irq_timer & 0xFFu);
        default:
            return 0xFFu;
    }
}

static void io_out(I8080 *c, uint8_t port, uint8_t val) {
    switch (port) {
        case 0x01: // UART TX
            if (c->uart_tx_len < 128) c->uart_tx[c->uart_tx_len++] = val;
            break;
        case 0x02: { // Feed byte into CRC-8 (poly 0x07)
            uint8_t crc = c->crc8_acc ^ val;
            for (int b = 0; b < 8; b++) {
                crc = (crc & 0x80u) ? (uint8_t)((crc << 1) ^ 0x07u) : (uint8_t)(crc << 1);
            }
            c->crc8_acc = crc;
            break;
        }
        case 0x03: // Arm periodic RST 7 timer
            c->irq_timer_reload = val;
            c->irq_timer = val;
            break;
        default:
            break;
    }
}

void i8080_reset(I8080 *c) {
    c->a = c->b = c->c = c->d = c->e = c->h = c->l = 0;
    c->f = 0x02u;
    c->sp = 0xFFF0u;
    c->pc = 0x0000u;
    c->inte = false;
    c->ei_delay = false;
    c->halted = false;
    c->irq_pending = false;
    c->irq_rst_vec = 7;
    c->uart_tx_len = 0;
    c->uart_rx_idx = 0;
    c->crc8_acc = 0xA5u;
    c->irq_timer = 0;
    c->irq_timer_reload = 0;
    c->cycles = 0;
    c->irq_count = 0;
    for (uint32_t i = 0; i < 65536u; i++) c->mem[i] = 0;
    for (uint32_t i = 0; i < 128u; i++) c->uart_tx[i] = 0;
    for (uint32_t i = 0; i < 64u; i++) c->uart_rx[i] = (uint8_t)((i * 17u + 0x41u) & 0x7Fu);
}

void i8080_raise_rst(I8080 *c, uint8_t rst_num) {
    c->irq_pending = true;
    c->irq_rst_vec = rst_num & 7u;
}

void i8080_step(I8080 *c) {
    // Periodic virtual timer IRQ injection
    if (c->irq_timer_reload > 0) {
        if (c->irq_timer > 0) {
            c->irq_timer--;
            if (c->irq_timer == 0) {
                i8080_raise_rst(c, 7);
            }
        }
    }

    if (c->irq_pending && c->inte && !c->ei_delay) {
        c->irq_pending = false;
        c->inte = false;
        c->halted = false;
        push16(c, c->pc);
        c->pc = (uint16_t)(c->irq_rst_vec * 8u);
        c->cycles += 11;
        c->irq_count++;
        return;
    }

    if (c->halted) {
        c->cycles += 4;
        return;
    }

    bool enable_after = c->ei_delay;
    c->ei_delay = false;

    uint8_t op = fetch8(c);
    uint8_t cyc = 4;

    if (op == 0x76u) { // HLT
        c->halted = true;
        cyc = 7;
    } else if ((op & 0xC0u) == 0x40u) { // MOV r, r'
        uint8_t dst = (op >> 3) & 7u;
        uint8_t src = op & 7u;
        set_r(c, dst, get_r(c, src));
        cyc = (dst == 6 || src == 6) ? 7u : 5u;
    } else if ((op & 0xC0u) == 0x80u) { // ALU A, r
        uint8_t v = get_r(c, op & 7u);
        switch ((op >> 3) & 7u) {
            case 0: alu_add(c, v, false); break;
            case 1: alu_add(c, v, true); break;
            case 2: alu_sub(c, v, false); break;
            case 3: alu_sub(c, v, true); break;
            case 4: alu_ana(c, v); break;
            case 5: alu_xra(c, v); break;
            case 6: alu_ora(c, v); break;
            default: alu_cmp(c, v); break;
        }
        cyc = ((op & 7u) == 6) ? 7u : 4u;
    } else {
        switch (op) {
            case 0x00: case 0x08: case 0x10: case 0x18:
            case 0x20: case 0x28: case 0x30: case 0x38:
                cyc = 4; break; // NOP + undocumented NOPs

            case 0x01: set_bc(c, fetch16(c)); cyc = 10; break;
            case 0x11: set_de(c, fetch16(c)); cyc = 10; break;
            case 0x21: set_hl(c, fetch16(c)); cyc = 10; break;
            case 0x31: c->sp = fetch16(c); cyc = 10; break;

            case 0x02: c->mem[get_bc(c)] = c->a; cyc = 7; break;
            case 0x12: c->mem[get_de(c)] = c->a; cyc = 7; break;
            case 0x22: { uint16_t a = fetch16(c); c->mem[a] = c->l; c->mem[(uint16_t)(a + 1)] = c->h; cyc = 16; break; }
            case 0x32: c->mem[fetch16(c)] = c->a; cyc = 13; break;

            case 0x0A: c->a = c->mem[get_bc(c)]; cyc = 7; break;
            case 0x1A: c->a = c->mem[get_de(c)]; cyc = 7; break;
            case 0x2A: { uint16_t a = fetch16(c); c->l = c->mem[a]; c->h = c->mem[(uint16_t)(a + 1)]; cyc = 16; break; }
            case 0x3A: c->a = c->mem[fetch16(c)]; cyc = 13; break;

            case 0x03: set_bc(c, (uint16_t)(get_bc(c) + 1)); cyc = 5; break;
            case 0x13: set_de(c, (uint16_t)(get_de(c) + 1)); cyc = 5; break;
            case 0x23: set_hl(c, (uint16_t)(get_hl(c) + 1)); cyc = 5; break;
            case 0x33: c->sp++; cyc = 5; break;

            case 0x0B: set_bc(c, (uint16_t)(get_bc(c) - 1)); cyc = 5; break;
            case 0x1B: set_de(c, (uint16_t)(get_de(c) - 1)); cyc = 5; break;
            case 0x2B: set_hl(c, (uint16_t)(get_hl(c) - 1)); cyc = 5; break;
            case 0x3B: c->sp--; cyc = 5; break;

            case 0x09: case 0x19: case 0x29: case 0x39: {
                uint16_t rhs = (op == 0x09) ? get_bc(c) : (op == 0x19) ? get_de(c) : (op == 0x29) ? get_hl(c) : c->sp;
                uint32_t sum = (uint32_t)get_hl(c) + (uint32_t)rhs;
                if (sum > 0xFFFFu) c->f |= I8080_FLAG_CY;
                else c->f &= (uint8_t)~I8080_FLAG_CY;
                set_hl(c, (uint16_t)sum);
                cyc = 10;
                break;
            }

            case 0x04: case 0x0C: case 0x14: case 0x1C:
            case 0x24: case 0x2C: case 0x34: case 0x3C: {
                uint8_t r = (op >> 3) & 7u;
                uint8_t old_v = get_r(c, r);
                uint8_t v = (uint8_t)(old_v + 1u);
                if ((old_v & 0x0Fu) == 0x0Fu) c->f |= I8080_FLAG_AC;
                else c->f &= (uint8_t)~I8080_FLAG_AC;
                set_r(c, r, v);
                set_szp(c, v);
                cyc = (r == 6) ? 10u : 5u;
                break;
            }
            case 0x05: case 0x0D: case 0x15: case 0x1D:
            case 0x25: case 0x2D: case 0x35: case 0x3D: {
                uint8_t r = (op >> 3) & 7u;
                uint8_t old_v = get_r(c, r);
                uint8_t v = (uint8_t)(old_v - 1u);
                if ((old_v & 0x0Fu) != 0x00u) c->f |= I8080_FLAG_AC;
                else c->f &= (uint8_t)~I8080_FLAG_AC;
                set_r(c, r, v);
                set_szp(c, v);
                cyc = (r == 6) ? 10u : 5u;
                break;
            }
            case 0x06: case 0x0E: case 0x16: case 0x1E:
            case 0x26: case 0x2E: case 0x36: case 0x3E: {
                uint8_t r = (op >> 3) & 7u;
                set_r(c, r, fetch8(c));
                cyc = (r == 6) ? 10u : 7u;
                break;
            }

            case 0x07: { // RLC
                uint8_t cy = (c->a >> 7) & 1u;
                c->a = (uint8_t)((c->a << 1) | cy);
                if (cy) c->f |= I8080_FLAG_CY; else c->f &= (uint8_t)~I8080_FLAG_CY;
                break;
            }
            case 0x0F: { // RRC
                uint8_t cy = c->a & 1u;
                c->a = (uint8_t)((c->a >> 1) | (cy << 7));
                if (cy) c->f |= I8080_FLAG_CY; else c->f &= (uint8_t)~I8080_FLAG_CY;
                break;
            }
            case 0x17: { // RAL
                uint8_t cy = (c->a >> 7) & 1u;
                c->a = (uint8_t)((c->a << 1) | ((c->f & I8080_FLAG_CY) ? 1u : 0u));
                if (cy) c->f |= I8080_FLAG_CY; else c->f &= (uint8_t)~I8080_FLAG_CY;
                break;
            }
            case 0x1F: { // RAR
                uint8_t cy = c->a & 1u;
                c->a = (uint8_t)((c->a >> 1) | ((c->f & I8080_FLAG_CY) ? 0x80u : 0u));
                if (cy) c->f |= I8080_FLAG_CY; else c->f &= (uint8_t)~I8080_FLAG_CY;
                break;
            }
            case 0x27: { // DAA
                uint8_t add = 0;
                uint8_t cy = (c->f & I8080_FLAG_CY) ? 1u : 0u;
                if ((c->f & I8080_FLAG_AC) || (c->a & 0x0Fu) > 9u) add = 0x06u;
                if (cy || (c->a >> 4) > 9u || ((c->a >> 4) >= 9u && (c->a & 0x0Fu) > 9u)) {
                    add |= 0x60u;
                    cy = 1u;
                }
                alu_add(c, add, false);
                if (cy) c->f |= I8080_FLAG_CY;
                break;
            }
            case 0x2F: c->a = ~c->a; break; // CMA
            case 0x37: c->f |= I8080_FLAG_CY; break; // STC
            case 0x3F: c->f ^= I8080_FLAG_CY; break; // CMC

            case 0xC9: case 0xD9: c->pc = pop16(c); cyc = 10; break;
            case 0xC0: case 0xC8: case 0xD0: case 0xD8:
            case 0xE0: case 0xE8: case 0xF0: case 0xF8:
                if (cond_ok(c, (op >> 3) & 7u)) { c->pc = pop16(c); cyc = 11; }
                else cyc = 5;
                break;

            case 0xC1: set_bc(c, pop16(c)); cyc = 10; break;
            case 0xD1: set_de(c, pop16(c)); cyc = 10; break;
            case 0xE1: set_hl(c, pop16(c)); cyc = 10; break;
            case 0xF1: { uint16_t p = pop16(c); c->a = (uint8_t)(p >> 8); c->f = norm_flags((uint8_t)p); cyc = 10; break; }

            case 0xC5: push16(c, get_bc(c)); cyc = 11; break;
            case 0xD5: push16(c, get_de(c)); cyc = 11; break;
            case 0xE5: push16(c, get_hl(c)); cyc = 11; break;
            case 0xF5: push16(c, ((uint16_t)c->a << 8) | norm_flags(c->f)); cyc = 11; break;

            case 0xC3: case 0xCB: c->pc = fetch16(c); cyc = 10; break;
            case 0xC2: case 0xCA: case 0xD2: case 0xDA:
            case 0xE2: case 0xEA: case 0xF2: case 0xFA: {
                uint16_t a = fetch16(c);
                if (cond_ok(c, (op >> 3) & 7u)) c->pc = a;
                cyc = 10;
                break;
            }
            case 0xCD: case 0xDD: case 0xED: case 0xFD: {
                uint16_t a = fetch16(c);
                push16(c, c->pc);
                c->pc = a;
                cyc = 17;
                break;
            }
            case 0xC4: case 0xCC: case 0xD4: case 0xDC:
            case 0xE4: case 0xEC: case 0xF4: case 0xFC: {
                uint16_t a = fetch16(c);
                if (cond_ok(c, (op >> 3) & 7u)) { push16(c, c->pc); c->pc = a; cyc = 17; }
                else cyc = 11;
                break;
            }

            case 0xC6: alu_add(c, fetch8(c), false); cyc = 7; break;
            case 0xCE: alu_add(c, fetch8(c), true); cyc = 7; break;
            case 0xD6: alu_sub(c, fetch8(c), false); cyc = 7; break;
            case 0xDE: alu_sub(c, fetch8(c), true); cyc = 7; break;
            case 0xE6: alu_ana(c, fetch8(c)); cyc = 7; break;
            case 0xEE: alu_xra(c, fetch8(c)); cyc = 7; break;
            case 0xF6: alu_ora(c, fetch8(c)); cyc = 7; break;
            case 0xFE: alu_cmp(c, fetch8(c)); cyc = 7; break;

            case 0xC7: case 0xCF: case 0xD7: case 0xDF:
            case 0xE7: case 0xEF: case 0xF7: case 0xFF:
                push16(c, c->pc);
                c->pc = (uint16_t)(op & 0x38u);
                cyc = 11;
                break;

            case 0xD3: io_out(c, fetch8(c), c->a); cyc = 10; break;
            case 0xDB: c->a = io_in(c, fetch8(c)); cyc = 10; break;

            case 0xE3: { // XTHL
                uint8_t lo = c->mem[c->sp];
                uint8_t hi = c->mem[(uint16_t)(c->sp + 1)];
                c->mem[c->sp] = c->l;
                c->mem[(uint16_t)(c->sp + 1)] = c->h;
                c->l = lo;
                c->h = hi;
                cyc = 18;
                break;
            }
            case 0xE9: c->pc = get_hl(c); cyc = 5; break; // PCHL
            case 0xEB: { uint8_t th = c->h, tl = c->l; c->h = c->d; c->l = c->e; c->d = th; c->e = tl; cyc = 4; break; } // XCHG
            case 0xF9: c->sp = get_hl(c); cyc = 5; break; // SPHL

            case 0xF3: c->inte = false; c->ei_delay = false; cyc = 4; break; // DI
            case 0xFB: c->ei_delay = true; cyc = 4; break; // EI
            default: break;
        }
    }

    if (enable_after) c->inte = true;
    c->cycles += cyc;
}
