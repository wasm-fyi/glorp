module rom_suite;

import cpu;

struct RomAsm {
    ubyte* rom;
    uint pos;

    void emit(ubyte b) nothrow @nogc {
        rom[pos++] = b;
    }

    void emit16(ushort v) nothrow @nogc {
        rom[pos++] = cast(ubyte)(v & 0xFF);
        rom[pos++] = cast(ubyte)(v >> 8);
    }
}

void build_gb_rom_suite(ref Lr35902 c) nothrow @nogc {
    ubyte* r = c.bus.rom.ptr;

    // ---------------------------------------------------------
    // Interrupt Vectors (0x0040 VBlank, 0x0048 STAT, 0x0050 Timer)
    // ---------------------------------------------------------
    // 0x0040 VBlank ISR: increment WRAM 0xC000, RETI
    {
        auto a = RomAsm(r, 0x0040);
        a.emit(0xF5); // PUSH AF
        a.emit(0xFA); a.emit16(0xC000); // LD A, (0xC000)
        a.emit(0x3C); // INC A
        a.emit(0xEA); a.emit16(0xC000); // LD (0xC000), A
        a.emit(0xF1); // POP AF
        a.emit(0xD9); // RETI
    }
    // 0x0048 STAT ISR: increment WRAM 0xC001, RETI
    {
        auto a = RomAsm(r, 0x0048);
        a.emit(0xF5);
        a.emit(0xFA); a.emit16(0xC001);
        a.emit(0x3C);
        a.emit(0xEA); a.emit16(0xC001);
        a.emit(0xF1);
        a.emit(0xD9);
    }
    // 0x0050 Timer ISR: increment WRAM 0xC002, RETI
    {
        auto a = RomAsm(r, 0x0050);
        a.emit(0xF5);
        a.emit(0xFA); a.emit16(0xC002);
        a.emit(0x3C);
        a.emit(0xEA); a.emit16(0xC002);
        a.emit(0xF1);
        a.emit(0xD9);
    }
    // 0x0028 RST 28h: mix A into WRAM 0xC003
    {
        auto a = RomAsm(r, 0x0028);
        a.emit(0xE5); // PUSH HL
        a.emit(0x21); a.emit16(0xC003); // LD HL, 0xC003
        a.emit(0xAE); // XOR (HL)
        a.emit(0x77); // LD (HL), A
        a.emit(0xE1); // POP HL
        a.emit(0xC9); // RET
    }

    // ---------------------------------------------------------
    // Bank 1 (0x4000..0x7FFF): ALU + DAA + CB-prefix Subroutine
    // ---------------------------------------------------------
    {
        auto a = RomAsm(r, 0x4000); // Bank 1 @ 0x4000
        // Routine at 0x4000: BCD DAA accumulator test (sum 1..25 in BCD)
        a.emit(0x06); a.emit(0x25); // LD B, 25
        a.emit(0x3E); a.emit(0x00); // LD A, 0
        a.emit(0x0E); a.emit(0x01); // LD C, 1
        // loop @ 0x4006:
        a.emit(0x81); // ADD A, C
        a.emit(0x27); // DAA
        a.emit(0x57); // LD D, A
        a.emit(0x79); // LD A, C
        a.emit(0xC6); a.emit(0x01); // ADD A, 1
        a.emit(0x27); // DAA
        a.emit(0x4F); // LD C, A
        a.emit(0x7A); // LD A, D
        a.emit(0x05); // DEC B
        a.emit(0x20); a.emit(0xF4); // JR NZ, -12 (back to ADD A, C)
        a.emit(0xEA); a.emit16(0xC010); // LD (0xC010), A

        // CB-prefix bit ops & (HL) memory RMW test
        a.emit(0x21); a.emit16(0xC020); // LD HL, 0xC020
        a.emit(0x36); a.emit(0xA5); // LD (HL), 0xA5
        a.emit(0xCB); a.emit(0x36); // SWAP (HL) -> 0x5A
        a.emit(0xCB); a.emit(0x06); // RLC (HL) -> 0xB4
        a.emit(0xCB); a.emit(0xCE); // SET 1, (HL) -> 0xB6
        a.emit(0xCB); a.emit(0xBE); // RES 7, (HL) -> 0x36
        a.emit(0xCB); a.emit(0x6E); // BIT 5, (HL) -> Z=0
        a.emit(0xF5); // PUSH AF (save flags)
        a.emit(0xE1); // POP HL
        a.emit(0x7D); // LD A, L
        a.emit(0xEA); a.emit16(0xC021); // LD (0xC021), A

        // Test ADD SP, e8 and LD HL, SP+e8
        a.emit(0xF8); a.emit(0xF8); // LD HL, SP - 8
        a.emit(0x7D); // LD A, L
        a.emit(0xEA); a.emit16(0xC022);
        a.emit(0x7C); // LD A, H
        a.emit(0xEA); a.emit16(0xC023);
        a.emit(0xE8); a.emit(0xFC); // ADD SP, -4
        a.emit(0xE8); a.emit(0x04); // ADD SP, +4
        a.emit(0xC9); // RET
    }

    // ---------------------------------------------------------
    // Bank 2 (0x8000 in ROM = Bank 2 @ 0x4000): Compressed Tile Data
    // ---------------------------------------------------------
    {
        uint base = 2 * 16384; // Bank 2
        // Simple RLE stream: (count, byte), 0x00 = end
        auto a = RomAsm(r, base);
        for (uint i = 0; i < 64; ++i) {
            ubyte count = cast(ubyte)((i & 7) + 2);
            ubyte val = cast(ubyte)((i * 37 + 0x55) & 0xFF);
            a.emit(count);
            a.emit(val);
        }
        a.emit(0x00);
    }

    // ---------------------------------------------------------
    // Bank 3 (0xC000 in ROM = Bank 3 @ 0x4000): CRC-16 Table & ERAM test
    // ---------------------------------------------------------
    {
        uint base = 3 * 16384;
        auto a = RomAsm(r, base);
        // Subroutine at 0x4000 (in Bank 3): copy 64 bytes from 0x4040 to ERAM 0xA000 with XOR transform
        a.emit(0x21); a.emit16(0x4040); // LD HL, 0x4040
        a.emit(0x11); a.emit16(0xA000); // LD DE, 0xA000
        a.emit(0x06); a.emit(0x40); // LD B, 64
        // loop @ 0x4008:
        a.emit(0x2A); // LDI A, (HL)
        a.emit(0xEE); a.emit(0x3C); // XOR 0x3C
        a.emit(0x12); // LD (DE), A
        a.emit(0x13); // INC DE
        a.emit(0x05); // DEC B
        a.emit(0x20); a.emit(0xF8); // JR NZ, -8
        a.emit(0xC9); // RET

        // Seed bytes at 0x4040
        for (uint i = 0; i < 64; ++i) {
            r[base + 0x40 + i] = cast(ubyte)((i * 53 + 17) & 0xFF);
        }
    }

    // ---------------------------------------------------------
    // Bank 0 Main Program @ 0x0100
    // ---------------------------------------------------------
    {
        auto a = RomAsm(r, 0x0100);
        // Jump over header area to 0x0150
        a.emit(0xC3); a.emit16(0x0150);
    }

    {
        auto a = RomAsm(r, 0x0150);
        // 1. Setup stack & disable interrupts
        a.emit(0x31); a.emit16(0xDFFF); // LD SP, 0xDFFF
        a.emit(0xF3); // DI

        // 2. Call Bank 1 ALU/DAA/CB suite (bank 1 active by default)
        a.emit(0xCD); a.emit16(0x4000); // CALL 0x4000

        // 3. Verify HALT bug: set IE=0x04 (Timer), IF=0x04, IME=0, execute HALT followed by INC B!
        // Because of HALT bug, PC fails to increment after fetching INC B, so INC B executes TWICE!
        a.emit(0x06); a.emit(0x00); // LD B, 0
        a.emit(0x3E); a.emit(0x04); // LD A, 0x04
        a.emit(0xE0); a.emit(0xFF); // LDH (IE), A
        a.emit(0xE0); a.emit(0x0F); // LDH (IF), A
        a.emit(0x76); // HALT (triggers halt_bug!)
        a.emit(0x04); // INC B (executed TWICE -> B == 2!)
        a.emit(0x78); // LD A, B
        a.emit(0xEA); a.emit16(0xC030); // LD (0xC030), A
        // Clear IF
        a.emit(0xAF); // XOR A
        a.emit(0xE0); a.emit(0x0F); // LDH (IF), A

        // 4. Test EI 1-instruction delay + Timer & VBlank & STAT interrupts
        a.emit(0x3E); a.emit(0x40); // LD A, 0x40 (LYC=LY STAT enable)
        a.emit(0xE0); a.emit(0x41); // LDH (STAT), A
        a.emit(0x3E); a.emit(0x10); // LD A, 16
        a.emit(0xE0); a.emit(0x45); // LDH (LYC), A
        a.emit(0x3E); a.emit(0xF8); // LD A, 0xF8
        a.emit(0xE0); a.emit(0x06); // LDH (TMA), A
        a.emit(0xE0); a.emit(0x05); // LDH (TIMA), A
        a.emit(0x3E); a.emit(0x05); // LD A, 0x05 (enable Timer, 16 T-cycles)
        a.emit(0xE0); a.emit(0x07); // LDH (TAC), A
        a.emit(0x3E); a.emit(0x07); // LD A, 0x07 (VBlank + STAT + Timer)
        a.emit(0xE0); a.emit(0xFF); // LDH (IE), A
        a.emit(0xFB); // EI (takes effect AFTER next instruction)
        a.emit(0x3E); a.emit(0x55); // LD A, 0x55 (executes before any IRQ)
        a.emit(0xEF); // RST 28h

        // Run a 300-iteration nested work loop while Timer/VBlank/STAT interrupts fire
        a.emit(0x01); a.emit16(0x012C); // LD BC, 300
        // workLoop:
        a.emit(0x79); // LD A, C
        a.emit(0x80); // ADD A, B
        a.emit(0xEF); // RST 28h
        a.emit(0x0B); // DEC BC
        a.emit(0x78); // LD A, B
        a.emit(0xB1); // OR C
        a.emit(0x20); a.emit(0xF8); // JR NZ, -8

        // Disable timer & interrupts cleanly
        a.emit(0xF3); // DI
        a.emit(0xAF);
        a.emit(0xE0); a.emit(0x07); // TAC = 0

        // 5. Switch to MBC1 Bank 2 and decompress RLE tile data to VRAM 0x8000
        a.emit(0x3E); a.emit(0x02);
        a.emit(0xEA); a.emit16(0x2000); // MBC1 rom_bank = 2
        a.emit(0x21); a.emit16(0x4000); // HL = 0x4000 (Bank 2)
        a.emit(0x11); a.emit16(0x8000); // DE = 0x8000 (VRAM)
        // rleOuter:
        a.emit(0x2A); // LDI A, (HL) -> count
        a.emit(0xB7); // OR A
        a.emit(0x28); a.emit(0x09); // JR Z, +9 (done)
        a.emit(0x47); // LD B, A
        a.emit(0x2A); // LDI A, (HL) -> byte
        // rleInner:
        a.emit(0x12); // LD (DE), A
        a.emit(0x13); // INC DE
        a.emit(0x05); // DEC B
        a.emit(0x20); a.emit(0xFB); // JR NZ, -5
        a.emit(0x18); a.emit(0xF3); // JR -13 (rleOuter)

        // 6. Enable MBC1 ERAM, switch to Bank 3, run Bank 3 transform routine
        a.emit(0x3E); a.emit(0x0A);
        a.emit(0xEA); a.emit16(0x0000); // Enable ERAM
        a.emit(0x3E); a.emit(0x03);
        a.emit(0xEA); a.emit16(0x2000); // MBC1 rom_bank = 3
        a.emit(0xCD); a.emit16(0x4000); // CALL 0x4000

        // 7. Build 160-byte OAM shadow table at WRAM 0xC100..0xC19F
        a.emit(0x21); a.emit16(0xC100);
        a.emit(0x06); a.emit(0xA0); // LD B, 160
        // oamFill:
        a.emit(0x78); // LD A, B
        a.emit(0xC6); a.emit(0x21); // ADD A, 0x21
        a.emit(0x22); // LDI (HL), A
        a.emit(0x05); // DEC B
        a.emit(0x20); a.emit(0xF9); // JR NZ, -7

        // 8. Install standard OAM DMA wait routine in HRAM (0xFF80) and invoke it!
        // HRAM routine: LDH (0x46), A; LD A, 40; wait: DEC A; JR NZ, -3; RET
        a.emit(0x21); a.emit16(0xFF80);
        a.emit(0x36); a.emit(0xE0); a.emit(0x23); // LDH (n), A
        a.emit(0x36); a.emit(0x46); a.emit(0x23); // n = 0x46
        a.emit(0x36); a.emit(0x3E); a.emit(0x23); // LD A, 40
        a.emit(0x36); a.emit(0x28); a.emit(0x23); // 40
        a.emit(0x36); a.emit(0x3D); a.emit(0x23); // DEC A
        a.emit(0x36); a.emit(0x20); a.emit(0x23); // JR NZ
        a.emit(0x36); a.emit(0xFD); a.emit(0x23); // -3
        a.emit(0x36); a.emit(0xC9); a.emit(0x23); // RET

        a.emit(0x3E); a.emit(0xC1); // LD A, 0xC1 (source 0xC100)
        a.emit(0xCD); a.emit16(0xFF80); // CALL 0xFF80

        // 9. Send summary bytes via Serial port (SB/SC)
        a.emit(0xFA); a.emit16(0xC010); // BCD result
        a.emit(0xE0); a.emit(0x01); // LDH (SB), A
        a.emit(0x3E); a.emit(0x81);
        a.emit(0xE0); a.emit(0x02); // LDH (SC), 0x81

        a.emit(0xFA); a.emit16(0xC030); // HALT bug result
        a.emit(0xE0); a.emit(0x01);
        a.emit(0x3E); a.emit(0x81);
        a.emit(0xE0); a.emit(0x02);

        // 10. Clean exit sentinel STOP 0x42
        a.emit(0x10); a.emit(0x42);
    }
}
