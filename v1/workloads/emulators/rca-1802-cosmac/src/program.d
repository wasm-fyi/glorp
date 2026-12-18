module program;

import cosmac;

@nogc nothrow:

struct Asm
{
    @nogc nothrow:
    Cosmac1802* cpu;
    ushort pc;

    void emit(ubyte b)
    {
        cpu.ram[pc++] = b;
    }

    void emit16(ushort v)
    {
        cpu.ram[pc++] = cast(ubyte)(v >> 8);
        cpu.ram[pc++] = cast(ubyte)(v & 0xFF);
    }

    void ldi16(ubyte reg, ushort val)
    {
        emit(0xF8); emit(cast(ubyte)(val >> 8));
        emit(cast(ubyte)(0xB0 | reg));
        emit(0xF8); emit(cast(ubyte)(val & 0xFF));
        emit(cast(ubyte)(0xA0 | reg));
    }

    ushort emitShortBranchPlaceholder(ubyte op)
    {
        emit(op);
        ushort patchAddr = pc;
        emit(0x00);
        return patchAddr;
    }

    void patchShortBranchHere(ushort patchAddr)
    {
        cpu.ram[patchAddr] = cast(ubyte)(pc & 0xFF);
    }
}

void loadCosmacProgram(Cosmac1802* cpu)
{
    cpu.reset();

    cpu.ef[0] = 1;
    cpu.ef[1] = 0;
    cpu.ef[2] = 1;
    cpu.ef[3] = 0;
    cpu.inPorts[1] = 0x5A;
    cpu.inPorts[2] = 0xA3;
    cpu.inPorts[3] = 0x3C;

    for (ushort i = 0; i < 64; i++)
        cpu.ram[0x0700 + i] = cast(ubyte)((i * 37 + 0x41) ^ (i >> 1));

    immutable ubyte[16] sortInit = [
        0x94, 0x12, 0xF3, 0x47, 0x08, 0xB1, 0x6A, 0x25,
        0xD9, 0x3E, 0x80, 0x03, 0xC4, 0x55, 0x71, 0x1F
    ];
    for (ushort i = 0; i < 16; i++)
        cpu.ram[0x0800 + i] = sortInit[i];

    Asm a;
    a.cpu = cpu;

    // --- 0x0000: Boot (P=0) ---
    a.pc = 0x0000;
    a.ldi16(2, 0x0FFF); // R2 = Stack
    a.ldi16(1, 0x0100); // R1 = ISR
    ushort r4PatchHi = cast(ushort)(a.pc + 1);
    ushort r4PatchLo = cast(ushort)(a.pc + 4);
    a.ldi16(4, 0x0140); // R4 = SCALL (patched below)
    ushort r5PatchHi = cast(ushort)(a.pc + 1);
    ushort r5PatchLo = cast(ushort)(a.pc + 4);
    a.ldi16(5, 0x0170); // R5 = SRET (patched below)
    a.ldi16(3, 0x0200); // R3 = Main
    a.emit(0xE2);       // SEX 2
    a.emit(0xD3);       // SEP 3

    // --- 0x0100: ISR (P=1) ---
    a.pc = 0x0100;
    ushort isrLoop = a.pc;
    a.emit(0x22);       // DEC 2 (keep R2 pointing to free byte below stack)
    a.emit(0x78);       // SAV: RAM[R2] = T
    a.emit(0x22);       // DEC 2
    a.emit(0x73);       // STXD: save D
    a.emit(0xF8); a.emit(0x00);
    a.emit(0x7E);       // SHLC: capture DF
    a.emit(0x73);       // STXD: save DF
    a.emit(0x19);       // INC 9 (IRQ counter)
    a.emit(0x7B);       // SEQ
    a.emit(0x69);       // INP 1 (writes free slot RAM[R2])
    a.emit(0x12);       // INC 2 (point to saved DF)
    a.emit(0x72);       // LDXA (D = saved DF, R2 -> saved D)
    a.emit(0xFE);       // SHL (restore DF? Wait: bit 0 -> bit 1, let's use SHR!)
    // Fix: SHLC put DF in bit 0, so SHR puts bit 0 back into DF!
    a.cpu.ram[a.pc - 1] = 0xF6; // SHR: DF = bit 0!
    a.emit(0x72);       // LDXA (D = saved D, R2 -> saved T)
    a.emit(0x70);       // RET (restores X, P, IE=1, R2++)
    a.emit(0x30); a.emit(cast(ubyte)(isrLoop & 0xFF));

    // --- 0x0140: SCALL (P=4) ---
    a.pc = 0x0140;
    ushort scallExit = a.pc;
    a.emit(0xD3);       // SEP 3
    ushort scallEntry = a.pc;
    a.emit(0xE2);       // SEX 2
    a.emit(0x86);       // GLO 6
    a.emit(0x73);       // STXD
    a.emit(0x96);       // GHI 6
    a.emit(0x73);       // STXD
    a.emit(0x83);       // GLO 3
    a.emit(0xA6);       // PLO 6
    a.emit(0x93);       // GHI 3
    a.emit(0xB6);       // PHI 6
    a.emit(0x46);       // LDA 6
    a.emit(0xB3);       // PHI 3
    a.emit(0x46);       // LDA 6
    a.emit(0xA3);       // PLO 3
    a.emit(0x30); a.emit(cast(ubyte)(scallExit & 0xFF));

    cpu.ram[r4PatchHi] = cast(ubyte)(scallEntry >> 8);
    cpu.ram[r4PatchLo] = cast(ubyte)(scallEntry & 0xFF);

    // --- 0x0170: SRET (P=5) ---
    a.pc = 0x0170;
    ushort sretExit = a.pc;
    a.emit(0xD3);       // SEP 3
    ushort sretEntry = a.pc;
    a.emit(0xE2);       // SEX 2
    a.emit(0x86);       // GLO 6
    a.emit(0xA3);       // PLO 3
    a.emit(0x96);       // GHI 6
    a.emit(0xB3);       // PHI 3
    a.emit(0x12);       // INC 2
    a.emit(0x72);       // LDXA
    a.emit(0xB6);       // PHI 6
    a.emit(0xF0);       // LDX
    a.emit(0xA6);       // PLO 6
    a.emit(0x30); a.emit(cast(ubyte)(sretExit & 0xFF));

    cpu.ram[r5PatchHi] = cast(ubyte)(sretEntry >> 8);
    cpu.ram[r5PatchLo] = cast(ubyte)(sretEntry & 0xFF);

    // --- 0x0200: Main Program (P=3) ---
    a.pc = 0x0200;
    ushort p1 = a.emitShortBranchPlaceholder(0x34); // B1
    a.emit(0x7A); // REQ
    a.patchShortBranchHere(p1);

    ushort p2 = a.emitShortBranchPlaceholder(0x3D); // BN2
    a.emit(0x7B); // SEQ
    a.patchShortBranchHere(p2);

    a.emit(0xC8); a.emit(0x00); a.emit(0x00); // LSKP

    // 2. CRC-16/XMODEM over 64 bytes at 0x0700
    a.ldi16(7, 0xFFFF);
    a.ldi16(8, 0x0700);
    a.ldi16(10, 64);
    ushort crcLoop = a.pc;
    a.emit(0x48);       // LDA 8
    a.emit(0xD4); a.emit16(0x0400);
    a.emit(0x2A);       // DEC 10
    a.emit(0x8A);       // GLO 10
    a.emit(0x3A); a.emit(cast(ubyte)(crcLoop & 0xFF));

    // Store CRC16 at 0x0880 & output OUT 1 / OUT 2
    a.ldi16(11, 0x0880);
    a.emit(0x97); a.emit(0x5B);
    a.emit(0xEB); a.emit(0x61); // OUT 1
    a.emit(0x87); a.emit(0x5B);
    a.emit(0x62);               // OUT 2
    a.emit(0xE2);               // SEX 2

    // 3. Call Fibonacci (0x0520)
    a.emit(0xD4); a.emit16(0x0520);

    // 4. Call Bubble sort (0x0480)
    a.emit(0xD4); a.emit16(0x0480);

    // 5. Read INP 2, add 0x17, OUT 3, IDL
    a.ldi16(12, 0x0890);
    a.emit(0xEC);       // SEX 12
    a.emit(0x6A);       // INP 2
    a.emit(0xFC); a.emit(0x17);
    a.emit(0x5C);       // STR 12
    a.emit(0x63);       // OUT 3
    a.emit(0xE2);       // SEX 2
    a.emit(0x00);       // IDL

    // --- 0x0400: CRC-16/XMODEM step (D = byte, R7 = CRC) ---
    a.pc = 0x0400;
    a.ldi16(14, 0x08A0);
    a.emit(0x5E);       // STR 14
    a.emit(0xEE);       // SEX 14
    a.emit(0x97);       // GHI 7
    a.emit(0xF3);       // XOR
    a.emit(0xB7);       // PHI 7
    a.emit(0xF8); a.emit(0x08);
    a.emit(0xAD);       // R13.lo = 8
    ushort bitLoop = a.pc;
    a.emit(0x87);       // GLO 7
    a.emit(0xFE);       // SHL
    a.emit(0xA7);       // PLO 7
    a.emit(0x97);       // GHI 7
    a.emit(0x7E);       // SHLC
    a.emit(0xB7);       // PHI 7
    ushort skipPoly = a.emitShortBranchPlaceholder(0x3B); // BNF skipPoly
    a.emit(0x97); a.emit(0xFB); a.emit(0x10); a.emit(0xB7);
    a.emit(0x87); a.emit(0xFB); a.emit(0x21); a.emit(0xA7);
    a.patchShortBranchHere(skipPoly);
    a.emit(0x2D);       // DEC 13
    a.emit(0x8D);       // GLO 13
    a.emit(0x3A); a.emit(cast(ubyte)(bitLoop & 0xFF));
    a.emit(0xE2);       // SEX 2
    a.emit(0xD5);       // SRET

    // --- 0x0480: Bubble Sort 16 bytes at 0x0800 ---
    a.pc = 0x0480;
    a.emit(0xF8); a.emit(15);
    a.emit(0xAA);       // R10.lo = 15
    ushort outerLoop = a.pc;
    a.ldi16(12, 0x0800);
    a.ldi16(13, 0x0801);
    a.emit(0x8A);
    a.emit(0xAB);       // R11.lo = outer count
    ushort innerLoop = a.pc;
    a.emit(0x0C);       // LDN 12 (D = a[i])
    a.emit(0xED);       // SEX 13
    a.emit(0xF5);       // SD: M[R13] - D, DF=1 if a[i+1] >= a[i]
    ushort noSwap = a.emitShortBranchPlaceholder(0x33); // BDF noSwap
    a.emit(0x0C);
    a.emit(0xAE);
    a.emit(0x0D);
    a.emit(0x5C);
    a.emit(0x8E);
    a.emit(0x5D);
    a.patchShortBranchHere(noSwap);
    a.emit(0x1C);
    a.emit(0x1D);
    a.emit(0x2B);
    a.emit(0x8B);
    a.emit(0x3A); a.emit(cast(ubyte)(innerLoop & 0xFF));
    a.emit(0x2A);
    a.emit(0x8A);
    a.emit(0x3A); a.emit(cast(ubyte)(outerLoop & 0xFF));
    a.emit(0xE2);
    a.emit(0xD5);

    // --- 0x0520: 16-bit Fibonacci (16 terms at 0x0840) ---
    a.pc = 0x0520;
    a.ldi16(10, 0);
    a.ldi16(11, 1);
    a.ldi16(12, 0x0840);
    a.ldi16(15, 0x08A2); // Scratch byte
    a.emit(0xF8); a.emit(16);
    a.emit(0xAD);       // R13.lo = 16
    ushort fibLoop = a.pc;
    a.emit(0x9A); a.emit(0x5C); a.emit(0x1C);
    a.emit(0x8A); a.emit(0x5C); a.emit(0x1C);
    a.emit(0xEF);       // SEX 15
    a.emit(0x8A); a.emit(0x5F); // STR 15 (R10.lo)
    a.emit(0x8B); a.emit(0xF4); // ADD
    a.emit(0xAE);               // PLO 14
    a.emit(0x9A); a.emit(0x5F); // STR 15 (R10.hi)
    a.emit(0x9B); a.emit(0x74); // ADC
    a.emit(0xBE);               // PHI 14
    a.emit(0x8B); a.emit(0xAA);
    a.emit(0x9B); a.emit(0xBA);
    a.emit(0x8E); a.emit(0xAB);
    a.emit(0x9E); a.emit(0xBB);
    a.emit(0x2D);
    a.emit(0x8D);
    a.emit(0x3A); a.emit(cast(ubyte)(fibLoop & 0xFF));
    a.emit(0xE2);
    a.emit(0xD5);
}
