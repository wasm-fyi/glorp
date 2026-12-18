#include "pic16f84.h"

void *memset(void *dst, int c, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    uint8_t v = (uint8_t)c;
    for (size_t i = 0; i < n; ++i) d[i] = v;
    return dst;
}

void *memcpy(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    for (size_t i = 0; i < n; ++i) d[i] = s[i];
    return dst;
}

static void push_stack(Pic16F84 *p, uint16_t addr) {
    p->stack[p->sp & 7u] = addr & 0x1FFFu;
    p->sp = (uint8_t)((p->sp + 1u) & 7u);
}

static uint16_t pop_stack(Pic16F84 *p) {
    p->sp = (uint8_t)((p->sp - 1u) & 7u);
    return p->stack[p->sp & 7u];
}

static uint16_t map_addr(const Pic16F84 *p, uint8_t f) {
    if (f == 0) {
        uint8_t fsr = p->ram[REG_FSR];
        if ((fsr & 0x7Fu) == 0) return 0;
        uint8_t bank = (p->ram[REG_STATUS] & ST_IRP) ? 0x80u : 0x00u;
        f = (uint8_t)(fsr & 0x7Fu);
        if (bank) f |= 0x80u;
    } else if (p->ram[REG_STATUS] & ST_RP0) {
        f |= 0x80u;
    }

    uint8_t lo = (uint8_t)(f & 0x7Fu);
    if (lo == 0x00u || lo == 0x02u || lo == 0x03u || lo == 0x04u || lo == 0x0Au || lo == 0x0Bu || lo >= 0x0Cu) {
        return lo;
    }
    return f;
}

static uint8_t reg_read(Pic16F84 *p, uint8_t f) {
    uint16_t addr = map_addr(p, f);
    if (addr == 0x00u) return 0;
    if (addr == REG_PCL) {
        return (uint8_t)(p->pc & 0xFFu);
    }
    return p->ram[addr];
}

static void reg_write(Pic16F84 *p, uint8_t f, uint8_t val) {
    uint16_t addr = map_addr(p, f);
    if (addr == 0x00u) return;

    if (addr == REG_PCL) {
        p->pc = (uint16_t)(((uint16_t)(p->ram[REG_PCLATH] & 0x1Fu) << 8) | val);
        p->ram[REG_PCL] = val;
        return;
    }
    if (addr == REG_TMR0) {
        p->ram[REG_TMR0] = val;
        p->prescaler_cnt = 0;
        return;
    }
    if (addr == REG_PORTB) {
        p->ram[REG_PORTB] = val;
        uint8_t out_val = (uint8_t)(val & (uint8_t)(~p->ram[REG_TRISB]));
        if (p->out_len < PIC_OUT_CAP) {
            p->out_buf[p->out_len++] = out_val;
        }
        return;
    }
    if (addr == REG_EECON2) {
        if (val == 0x55u) {
            p->ee_unlock_step = 1u;
        } else if (val == 0xAAu && p->ee_unlock_step == 1u) {
            p->ee_unlock_step = 2u;
        } else {
            p->ee_unlock_step = 0u;
        }
        return;
    }
    if (addr == REG_EECON1) {
        uint8_t ee_addr = (uint8_t)(p->ram[REG_EEADR] & 0x3Fu);
        if (val & EE_RD) {
            p->ram[REG_EEDATA] = p->eeprom[ee_addr];
            val &= (uint8_t)(~EE_RD);
        }
        if ((val & EE_WR) && (val & EE_WREN) && p->ee_unlock_step == 2u) {
            p->eeprom[ee_addr] = p->ram[REG_EEDATA];
            val &= (uint8_t)(~EE_WR);
            val |= EE_EEIF;
            p->ee_unlock_step = 0u;
        }
        p->ram[REG_EECON1] = (uint8_t)(val & 0x1Fu);
        return;
    }
    p->ram[addr] = val;
}

static inline void set_z(Pic16F84 *p, uint8_t v) {
    if (v == 0) p->ram[REG_STATUS] |= ST_Z;
    else p->ram[REG_STATUS] &= (uint8_t)(~ST_Z);
}

static inline void set_c(Pic16F84 *p, int on) {
    if (on) p->ram[REG_STATUS] |= ST_C;
    else p->ram[REG_STATUS] &= (uint8_t)(~ST_C);
}

static inline void set_dc(Pic16F84 *p, int on) {
    if (on) p->ram[REG_STATUS] |= ST_DC;
    else p->ram[REG_STATUS] &= (uint8_t)(~ST_DC);
}

static void tick_tmr0(Pic16F84 *p, uint32_t cycles) {
    uint8_t opt = p->ram[REG_OPTION];
    if (opt & 0x20u) return; // T0CS external clock ignored here
    uint8_t psa = (uint8_t)((opt >> 3) & 1u);
    uint8_t prescale = psa ? 1u : (uint8_t)(1u << ((opt & 0x07u) + 1u));

    for (uint32_t i = 0; i < cycles; ++i) {
        p->cycles += 1;
        p->prescaler_cnt += 1;
        if (p->prescaler_cnt >= prescale) {
            p->prescaler_cnt = 0;
            uint8_t t = (uint8_t)(p->ram[REG_TMR0] + 1u);
            p->ram[REG_TMR0] = t;
            if (t == 0) {
                p->ram[REG_INTCON] |= INT_T0IF;
            }
        }
    }
}

void pic_init(Pic16F84 *p) {
    for (uint32_t i = 0; i < PIC_ROM_WORDS; ++i) p->rom[i] = 0;
    for (uint32_t i = 0; i < 256u; ++i) p->ram[i] = 0;
    for (uint32_t i = 0; i < 64u; ++i) p->eeprom[i] = 0;
    for (uint32_t i = 0; i < 8u; ++i) p->stack[i] = 0;
    p->sp = 0;
    p->w = 0;
    p->pc = 0;
    p->prescaler_cnt = 0;
    p->ee_unlock_step = 0;
    p->skip_next = 0;
    p->halted = 0;
    p->isr_count = 0;
    p->cycles = 0;
    p->out_len = 0;

    p->ram[REG_STATUS] = ST_TO | ST_PD;
    p->ram[REG_OPTION] = 0xFFu;
    p->ram[REG_TRISA]  = 0x1Fu;
    p->ram[REG_TRISB]  = 0xFFu;
}

int pic_step(Pic16F84 *p) {
    if (p->halted) return 0;

    // Check TMR0 interrupt when not in middle of a skip
    if (!p->skip_next) {
        uint8_t intcon = p->ram[REG_INTCON];
        if ((intcon & INT_GIE) && ((intcon & INT_T0IE) && (intcon & INT_T0IF))) {
            p->ram[REG_INTCON] &= (uint8_t)(~INT_GIE);
            push_stack(p, p->pc);
            p->pc = 0x0004u;
            p->isr_count += 1;
            tick_tmr0(p, 2u);
            return 1;
        }
    }

    uint16_t instr = p->rom[p->pc & (PIC_ROM_WORDS - 1u)] & 0x3FFFu;
    p->pc = (uint16_t)((p->pc + 1u) & 0x1FFFu);

    if (p->skip_next) {
        p->skip_next = 0;
        tick_tmr0(p, 1u);
        return 1;
    }

    uint32_t cyc = 1u;

    if ((instr & 0x3000u) == 0x0000u) {
        // Byte-oriented or control (00 xxxx xxxx xxxx)
        uint8_t f = (uint8_t)(instr & 0x7Fu);
        uint8_t d = (uint8_t)((instr >> 7) & 1u);
        uint8_t op = (uint8_t)((instr >> 8) & 0x3Fu);

        if (instr == 0x0000u || instr == 0x0020u || instr == 0x0040u || instr == 0x0060u) {
            // NOP
        } else if (instr == 0x0008u) { // RETURN
            p->pc = pop_stack(p);
            cyc = 2u;
        } else if (instr == 0x0009u) { // RETFIE
            p->pc = pop_stack(p);
            p->ram[REG_INTCON] |= INT_GIE;
            cyc = 2u;
        } else if (instr == 0x0063u) { // SLEEP (used as program halt here)
            p->ram[REG_STATUS] &= (uint8_t)(~ST_PD);
            p->ram[REG_STATUS] |= ST_TO;
            p->halted = 1;
        } else if (instr == 0x0064u) { // CLRWDT
            p->prescaler_cnt = 0;
            p->ram[REG_STATUS] |= (ST_TO | ST_PD);
        } else if (op == 0x00u && d == 1u) { // MOVWF f
            reg_write(p, f, p->w);
        } else if (op == 0x01u) { // CLRF f / CLRW
            if (d) reg_write(p, f, 0);
            else p->w = 0;
            set_z(p, 0);
        } else {
            uint8_t v = reg_read(p, f);
            uint8_t res = v;
            int write_res = 1;
            switch (op) {
                case 0x02u: { // SUBWF f,d (f - W)
                    int diff = (int)v - (int)p->w;
                    res = (uint8_t)(diff & 0xFF);
                    set_c(p, diff >= 0);
                    set_dc(p, (int)(v & 0x0Fu) - (int)(p->w & 0x0Fu) >= 0);
                    set_z(p, res);
                    break;
                }
                case 0x03u: // DECF
                    res = (uint8_t)(v - 1u);
                    set_z(p, res);
                    break;
                case 0x04u: // IORWF
                    res = (uint8_t)(v | p->w);
                    set_z(p, res);
                    break;
                case 0x05u: // ANDWF
                    res = (uint8_t)(v & p->w);
                    set_z(p, res);
                    break;
                case 0x06u: // XORWF
                    res = (uint8_t)(v ^ p->w);
                    set_z(p, res);
                    break;
                case 0x07u: { // ADDWF
                    uint16_t sum = (uint16_t)v + (uint16_t)p->w;
                    res = (uint8_t)(sum & 0xFFu);
                    set_c(p, sum > 0xFFu);
                    set_dc(p, ((v & 0x0Fu) + (p->w & 0x0Fu)) > 0x0Fu);
                    set_z(p, res);
                    break;
                }
                case 0x08u: // MOVF
                    res = v;
                    set_z(p, res);
                    break;
                case 0x09u: // COMF
                    res = (uint8_t)(~v);
                    set_z(p, res);
                    break;
                case 0x0Au: // INCF
                    res = (uint8_t)(v + 1u);
                    set_z(p, res);
                    break;
                case 0x0Bu: // DECFSZ
                    res = (uint8_t)(v - 1u);
                    if (res == 0) p->skip_next = 1;
                    break;
                case 0x0Cu: { // RRF
                    uint8_t cin = (p->ram[REG_STATUS] & ST_C) ? 0x80u : 0x00u;
                    set_c(p, (v & 0x01u) != 0);
                    res = (uint8_t)((v >> 1) | cin);
                    break;
                }
                case 0x0Du: { // RLF
                    uint8_t cin = (p->ram[REG_STATUS] & ST_C) ? 0x01u : 0x00u;
                    set_c(p, (v & 0x80u) != 0);
                    res = (uint8_t)((v << 1) | cin);
                    break;
                }
                case 0x0Eu: // SWAPF
                    res = (uint8_t)(((v & 0x0Fu) << 4) | (v >> 4));
                    break;
                case 0x0Fu: // INCFSZ
                    res = (uint8_t)(v + 1u);
                    if (res == 0) p->skip_next = 1;
                    break;
                default:
                    write_res = 0;
                    p->halted = 1;
                    break;
            }
            if (write_res) {
                if (d) reg_write(p, f, res);
                else p->w = res;
            }
        }
    } else if ((instr & 0x3000u) == 0x1000u) {
        // Bit-oriented (01 bb bff fff ffff)
        uint8_t op = (uint8_t)((instr >> 10) & 3u);
        uint8_t bit = (uint8_t)((instr >> 7) & 7u);
        uint8_t f = (uint8_t)(instr & 0x7Fu);
        uint8_t mask = (uint8_t)(1u << bit);
        uint8_t v = reg_read(p, f);

        switch (op) {
            case 0: reg_write(p, f, (uint8_t)(v & (uint8_t)(~mask))); break; // BCF
            case 1: reg_write(p, f, (uint8_t)(v | mask)); break;              // BSF
            case 2: if ((v & mask) == 0) p->skip_next = 1; break;             // BTFSC
            case 3: if ((v & mask) != 0) p->skip_next = 1; break;             // BTFSS
        }
    } else if ((instr & 0x2000u) == 0x2000u) {
        if ((instr & 0x3000u) == 0x2000u) {
            // CALL (10 0k kkkk kkkk k) or GOTO (10 1k kkkk kkkk k)
            uint16_t k11 = instr & 0x7FFu;
            uint16_t pclath_hi = (uint16_t)((p->ram[REG_PCLATH] & 0x18u) << 8);
            if ((instr & 0x0800u) == 0) {
                push_stack(p, p->pc);
            }
            p->pc = (uint16_t)(pclath_hi | k11);
            cyc = 2u;
        } else {
            // Literal & control (11 xxxx kkkk kkkk)
            uint8_t k = (uint8_t)(instr & 0xFFu);
            uint8_t op = (uint8_t)((instr >> 8) & 0x3Fu);
            if ((op & 0x3Cu) == 0x30u) { // MOVLW
                p->w = k;
            } else if ((op & 0x3Cu) == 0x34u) { // RETLW
                p->w = k;
                p->pc = pop_stack(p);
                cyc = 2u;
            } else if (op == 0x38u) { // IORLW
                p->w |= k;
                set_z(p, p->w);
            } else if (op == 0x39u) { // ANDLW
                p->w &= k;
                set_z(p, p->w);
            } else if (op == 0x3Au) { // XORLW
                p->w ^= k;
                set_z(p, p->w);
            } else if (op == 0x3Cu || op == 0x3Du) { // SUBLW (k - W)
                int diff = (int)k - (int)p->w;
                p->w = (uint8_t)(diff & 0xFF);
                set_c(p, diff >= 0);
                set_dc(p, (int)(k & 0x0Fu) - (int)(p->w & 0x0Fu) >= 0);
                set_z(p, p->w);
            } else if (op == 0x3Eu || op == 0x3Fu) { // ADDLW
                uint16_t sum = (uint16_t)k + (uint16_t)p->w;
                set_dc(p, ((k & 0x0Fu) + (p->w & 0x0Fu)) > 0x0Fu);
                p->w = (uint8_t)(sum & 0xFFu);
                set_c(p, sum > 0xFFu);
                set_z(p, p->w);
            } else {
                p->halted = 1;
            }
        }
    }

    tick_tmr0(p, cyc);
    return !p->halted;
}

uint64_t pic_run(Pic16F84 *p, uint32_t max_steps) {
    uint32_t n = 0;
    while (!p->halted && n < max_steps) {
        pic_step(p);
        n++;
    }
    return p->cycles;
}
