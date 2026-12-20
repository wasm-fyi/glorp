module snes_programs;

import cpu65816;
import exec65816;

struct Asm65816 {
    cpu65816::SnesBus* bus;
    char bank;
    ushort pc;
}

fn void emit8(Asm65816* a, char b) @inline {
    a.bus.rom[a.bank & (cpu65816::ROM_BANKS - 1)][a.pc - 0x8000] = b;
    a.pc++;
}

fn void emit16(Asm65816* a, ushort w) @inline {
    emit8(a, (char)(w & 0xFF));
    emit8(a, (char)((w >> 8) & 0xFF));
}

fn void emit24(Asm65816* a, char bank, ushort addr) @inline {
    emit16(a, addr);
    emit8(a, bank);
}

fn void set_vector(cpu65816::SnesBus* bus, ushort vec, ushort target) {
    bus.rom[0][vec - 0x8000] = (char)(target & 0xFF);
    bus.rom[0][vec + 1 - 0x8000] = (char)((target >> 8) & 0xFF);
}

// Build a rich multi-bank 65C816 SNES test suite covering:
// 1) Native mode entry (CLC; XCE), 16-bit M/X, stack-relative frame & JSL/RTL across banks $00->$01
// 2) MVN / MVP cross-bank block moves ($02 -> $7E -> $7F)
// 3) Dynamic SEP #$20 / REP #$20 8/16-bit mode switching + XBA + 16-bit BCD arithmetic
// 4) SNES Mode-7 matrix math ($211B/$211C) + hardware mul/div ($4202/$4204) + BRK/COP trap
fn void load_snes_suite(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus, uint seed) {
    cpu65816::bus_reset(bus);

    // Seed Bank $02 ROM source table (2048 bytes of procedural tile/palette data)
    uint rng = seed;
    for (uint i = 0; i < 2048; i++) {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        bus.rom[2][i] = (char)(rng & 0xFF);
    }

    // Native COP ($FFE4) & BRK ($FFE6) handlers at $00:8F00 / $00:8F20
    set_vector(bus, 0xFFFC, 0x8000); // Reset -> $00:8000
    set_vector(bus, 0xFFE4, 0x8F00); // Native COP
    set_vector(bus, 0xFFE6, 0x8F20); // Native BRK

    Asm65816 a_cop = { .bus = bus, .bank = 0, .pc = 0x8F00 };
    emit8(&a_cop, 0x1A); // INC A
    emit8(&a_cop, 0x40); // RTI

    Asm65816 a_brk = { .bus = bus, .bank = 0, .pc = 0x8F20 };
    emit8(&a_brk, 0xEB); // XBA
    emit8(&a_brk, 0x40); // RTI

    // Bank $01 Subroutine at $01:8000:
    // Computes CRC-like 16-bit fold over 512 bytes in Bank $7E:0000..01FF using long,X & stack-relative
    Asm65816 a1 = { .bus = bus, .bank = 1, .pc = 0x8000 };
    emit8(&a1, 0x08); // PHP
    emit8(&a1, 0xC2); emit8(&a1, 0x30); // REP #$30 (16-bit A, X, Y)
    emit8(&a1, 0xA9); emit16(&a1, (ushort)(0x1D0F ^ (seed & 0xFFFF))); // LDA #init
    emit8(&a1, 0x48); // PHA (stack-relative accumulator slot at 1,S)
    emit8(&a1, 0xA2); emit16(&a1, 0x0000); // LDX #$0000
    ushort loop_b1 = a1.pc;
    emit8(&a1, 0xBF); emit24(&a1, 0x7E, 0x0000); // LDA $7E0000,X (24-bit long indexed!)
    emit8(&a1, 0x43); emit8(&a1, 0x01); // wait: EOR 1,S isn't 0x43, 0x43 is EOR sr,S! Yes: 0x43 = EOR sr,S
    emit8(&a1, 0x0A); // ASL A
    emit8(&a1, 0x90); emit8(&a1, 0x03); // BCC +3
    emit8(&a1, 0x49); emit16(&a1, 0x1021); // EOR #$1021
    emit8(&a1, 0x83); emit8(&a1, 0x01); // STA 1,S
    emit8(&a1, 0xE8); // INX
    emit8(&a1, 0xE8); // INX
    emit8(&a1, 0xE0); emit16(&a1, 512); // CPX #512
    int rel_b1 = (int)loop_b1 - (int)(a1.pc + 2);
    emit8(&a1, 0x90); emit8(&a1, (char)(rel_b1 & 0xFF)); // BCC loop_b1
    emit8(&a1, 0x68); // PLA
    emit8(&a1, 0x28); // PLP
    emit8(&a1, 0x6B); // RTL

    // Bank $00 Main Program at $00:8000
    Asm65816 a0 = { .bus = bus, .bank = 0, .pc = 0x8000 };
    // 1. Switch from 6502 emulation mode to 65816 native mode
    emit8(&a0, 0x18); // CLC
    emit8(&a0, 0xFB); // XCE
    emit8(&a0, 0xC2); emit8(&a0, 0x30); // REP #$30 (16-bit M & X)
    emit8(&a0, 0xA9); emit16(&a0, 0x1FFF); // LDA #$1FFF
    emit8(&a0, 0x1B); // TCS (SP = $1FFF)
    emit8(&a0, 0xA9); emit16(&a0, 0x0200); // LDA #$0200
    emit8(&a0, 0x5B); // TCD (Direct Page = $0200)

    // 2. MVN block move: Copy 1024 bytes from ROM $02:8000 -> WRAM $7E:0000
    emit8(&a0, 0xA9); emit16(&a0, 1023); // C = count - 1
    emit8(&a0, 0xA2); emit16(&a0, 0x8000); // X = src $8000
    emit8(&a0, 0xA0); emit16(&a0, 0x0000); // Y = dst $0000
    emit8(&a0, 0x54); emit8(&a0, 0x7E); emit8(&a0, 0x02); // MVN dst=$7E, src=$02

    // 3. MVP reverse block move: Copy 512 bytes from $7E:01FF down -> $7F:05FF down
    emit8(&a0, 0xA9); emit16(&a0, 511);
    emit8(&a0, 0xA2); emit16(&a0, 0x01FF);
    emit8(&a0, 0xA0); emit16(&a0, 0x05FF);
    emit8(&a0, 0x44); emit8(&a0, 0x7F); emit8(&a0, 0x7E); // MVP dst=$7F, src=$7E

    // 4. Call Bank $01 CRC routine via JSL
    emit8(&a0, 0x22); emit24(&a0, 0x01, 0x8000); // JSL $01:8000
    emit8(&a0, 0x8F); emit24(&a0, 0x7E, 0x0800); // STA $7E:0800 (store 16-bit CRC)

    // 5. Dynamic M=1 (8-bit A) vs X=0 (16-bit X/Y) byte processing loop over $7E:0000..01FF
    emit8(&a0, 0xE2); emit8(&a0, 0x20); // SEP #$20 (8-bit A, 16-bit X/Y)
    emit8(&a0, 0xA9); emit8(&a0, (char)(seed & 0xFF)); // LDA #seed_lo (8-bit!)
    emit8(&a0, 0xEB); // XBA (save in B high byte)
    emit8(&a0, 0xA2); emit16(&a0, 0x0000); // LDX #0 (16-bit!)
    ushort loop_m8 = a0.pc;
    emit8(&a0, 0xBF); emit24(&a0, 0x7E, 0x0000); // LDA $7E0000,X (8-bit load)
    emit8(&a0, 0x49); emit8(&a0, 0x5A); // EOR #$5A
    emit8(&a0, 0x9F); emit24(&a0, 0x7F, 0x1000); // STA $7F1000,X
    emit8(&a0, 0xE8); // INX
    emit8(&a0, 0xE0); emit16(&a0, 512); // CPX #512
    int rel_m8 = (int)loop_m8 - (int)(a0.pc + 2);
    emit8(&a0, 0x90); emit8(&a0, (char)(rel_m8 & 0xFF)); // BCC loop_m8

    // 6. Test 16-bit BCD arithmetic (D=1) + 8-bit BCD arithmetic
    emit8(&a0, 0xC2); emit8(&a0, 0x20); // REP #$20 (back to 16-bit A)
    emit8(&a0, 0xF8); // SED
    emit8(&a0, 0x18); // CLC
    emit8(&a0, 0xA9); emit16(&a0, 0x1995); // LDA #$1995
    emit8(&a0, 0x69); emit16(&a0, 0x2468); // ADC #$2468 -> $4463 in BCD!
    emit8(&a0, 0x8F); emit24(&a0, 0x7E, 0x0802);
    emit8(&a0, 0x38); // SEC
    emit8(&a0, 0xE9); emit16(&a0, 0x0589); // SBC #$0589
    emit8(&a0, 0x8F); emit24(&a0, 0x7E, 0x0804);
    emit8(&a0, 0xD8); // CLD

    // 7. SNES Mode-7 hardware signed multiply ($211B/$211C) + CPU mul/div ($4202..$4206)
    emit8(&a0, 0xA2); emit16(&a0, 0x0000); // LDX #0
    ushort loop_m7 = a0.pc;
    emit8(&a0, 0xE2); emit8(&a0, 0x20); // SEP #$20 (8-bit writes to SNES PPU/CPU regs)
    emit8(&a0, 0xBF); emit24(&a0, 0x7E, 0x0000); // LDA $7E0000,X
    emit8(&a0, 0x8F); emit24(&a0, 0x00, 0x211B); // STA $211B lo
    emit8(&a0, 0xBF); emit24(&a0, 0x7E, 0x0001);
    emit8(&a0, 0x8F); emit24(&a0, 0x00, 0x211B); // STA $211B hi
    emit8(&a0, 0xBF); emit24(&a0, 0x7F, 0x0400);
    emit8(&a0, 0x8F); emit24(&a0, 0x00, 0x211C); // triggers Mode-7 mul
    emit8(&a0, 0x8F); emit24(&a0, 0x00, 0x4202); // WRMPYA
    emit8(&a0, 0xA9); emit8(&a0, 0x29);
    emit8(&a0, 0x8F); emit24(&a0, 0x00, 0x4203); // WRMPYB
    emit8(&a0, 0xC2); emit8(&a0, 0x20); // REP #$20 (16-bit read)
    emit8(&a0, 0xAF); emit24(&a0, 0x00, 0x2134); // MPYL/M
    emit8(&a0, 0x6F); emit24(&a0, 0x00, 0x4216); // ADC RDMPY
    emit8(&a0, 0x9F); emit24(&a0, 0x7F, 0x2000); // STA $7F2000,X
    emit8(&a0, 0xE8); emit8(&a0, 0xE8);
    emit8(&a0, 0xE0); emit16(&a0, 256);
    int rel_m7 = (int)loop_m7 - (int)(a0.pc + 2);
    emit8(&a0, 0x90); emit8(&a0, (char)(rel_m7 & 0xFF)); // BCC loop_m7

    // 8. Exercise COP and BRK native traps
    emit8(&a0, 0xA9); emit16(&a0, 0x1234);
    emit8(&a0, 0x02); emit8(&a0, 0x42); // COP #$42 -> INC A ($1235)
    emit8(&a0, 0x00); emit8(&a0, 0x99); // BRK #$99 -> XBA ($3512)
    emit8(&a0, 0x8F); emit24(&a0, 0x7E, 0x0806);

    // 9. Direct-page indirect long pointer [dp],Y check
    emit8(&a0, 0xA9); emit16(&a0, 0x1000);
    emit8(&a0, 0x85); emit8(&a0, 0x10); // STA dp+$10 = $1000
    emit8(&a0, 0xE2); emit8(&a0, 0x20); // SEP #$20
    emit8(&a0, 0xA9); emit8(&a0, 0x7F);
    emit8(&a0, 0x85); emit8(&a0, 0x12); // bank $7F at dp+$12
    emit8(&a0, 0xC2); emit8(&a0, 0x20); // REP #$20
    emit8(&a0, 0xA0); emit16(&a0, 0x0020); // LDY #$20
    emit8(&a0, 0xB7); emit8(&a0, 0x10); // LDA [$10],Y -> reads $7F:1020
    emit8(&a0, 0x8F); emit24(&a0, 0x7E, 0x0808);

    emit8(&a0, 0xDB); // STP

    cpu65816::cpu_reset(cpu, bus);
}
