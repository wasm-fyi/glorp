module programs;

import cpu;

private struct Asm86 {
    V30CPU* c;
    ushort seg;
    ushort off;

    void b(ubyte v) nothrow @nogc {
        c.write8(seg, off, v);
        off = cast(ushort)(off + 1);
    }

    void w(ushort v) nothrow @nogc {
        c.write16(seg, off, v);
        off = cast(ushort)(off + 2);
    }

    void patchRel8(ushort pos, ushort target) nothrow @nogc {
        byte rel = cast(byte)(cast(int)target - cast(int)(pos + 1));
        c.write8(seg, pos, cast(ubyte)rel);
    }

    void patchRel16(ushort pos, ushort target) nothrow @nogc {
        short rel = cast(short)(cast(int)target - cast(int)(pos + 2));
        c.write16(seg, pos, cast(ushort)rel);
    }
}

private uint xorshift32(ref uint s) nothrow @nogc {
    s ^= s << 13;
    s ^= s >> 17;
    s ^= s << 5;
    return s;
}

// Loads a complete multi-segment Intel 8086 / NEC V30 real-mode benchmark suite:
//   CS = 0x0800 (code + INT 0x21 handler)
//   DS = 0x1000 (64KB data segment: BCD tables, S-box LUT, 16-bit DSP array)
//   ES = 0x2000 (64KB extra segment: REP string targets & cross-segment workspace)
//   SS = 0x3000 (64KB stack segment + stack-local ModR/M frames)
void loadV30Program(ref V30CPU c, uint seed) nothrow @nogc {
    uint rng = seed ? seed : 0x8086BEEFu;

    enum ushort SEG_CODE = 0x0800;
    enum ushort SEG_DATA = 0x1000;
    enum ushort SEG_XTRA = 0x2000;
    enum ushort SEG_STAK = 0x3000;

    // -------------------------------------------------------------------------
    // 1. Seed deterministic data tables in DS=0x1000:
    //    - 0x0000..0x00FF: 256-byte bijective S-box for XLAT substitution
    //    - 0x0200..0x09FF: 2048-byte source buffer for REP MOVSW/MOVSB/CMPSB/SCASB
    //    - 0x1000..0x17FF: 256 x 8-byte packed BCD operands A (DAA/DAS)
    //    - 0x1800..0x1FFF: 256 x 8-byte packed BCD operands B
    //    - 0x2000..0x27FF: 1024 x 16-bit signed integers for V30 DSP & ModR/M
    // -------------------------------------------------------------------------
    foreach (i; 0 .. 256) {
        c.write8(SEG_DATA, cast(ushort)i, cast(ubyte)((i * 73 + 41) & 0xFF));
    }
    foreach (i; 0 .. 2048) {
        ubyte v = cast(ubyte)(xorshift32(rng) & 0xFF);
        if (v == 0xFE) v = 0xFD; // reserve 0xFE as SCASB needle
        c.write8(SEG_DATA, cast(ushort)(0x0200 + i), v);
    }
    // Place deterministic SCASB needle bytes in the 2KB stream
    c.write8(SEG_DATA, 0x0200 + 731, 0xFE);
    c.write8(SEG_DATA, 0x0200 + 1649, 0xFE);

    foreach (i; 0 .. 256 * 8) {
        uint r1 = xorshift32(rng);
        uint r2 = xorshift32(rng);
        ubyte b1 = cast(ubyte)(((r1 % 10) << 4) | ((r1 >> 8) % 10));
        ubyte b2 = cast(ubyte)(((r2 % 10) << 4) | ((r2 >> 8) % 10));
        c.write8(SEG_DATA, cast(ushort)(0x1000 + i), b1);
        c.write8(SEG_DATA, cast(ushort)(0x1800 + i), b2);
    }
    foreach (i; 0 .. 1024) {
        ushort v = cast(ushort)(xorshift32(rng) & 0xFFFF);
        c.write16(SEG_DATA, cast(ushort)(0x2000 + i * 2), v);
    }

    // -------------------------------------------------------------------------
    // 2. Assemble INT 0x21 service handler @ CS:0x0600 (install in IVT 0x0000:0x0084)
    //    Service routine: PUSHA; mixes AX/BX/DX using V30 IMUL imm8 + ROR imm8;
    //    increments DS:[0x3000] call counter; writes digest to DS:[0x3002]; POPA; IRET!
    // -------------------------------------------------------------------------
    Asm86 a;
    a.c = &c;
    a.seg = SEG_CODE;
    a.off = 0x0600;
    ushort int21Off = a.off;

    a.b(0x60); // PUSHA
    // INC word ptr DS:[0x3000]: FF 06 00 30
    a.b(0xFF); a.b(0x06); a.w(0x3000);
    // IMUL DX, AX, 13 (6B D0 0D)
    a.b(0x6B); a.b(0xD0); a.b(13);
    // ROR DX, 5 (C1 CA 05)
    a.b(0xC1); a.b(0xCA); a.b(5);
    // XOR DX, BX (31 DA)
    a.b(0x31); a.b(0xDA);
    // ADD word ptr DS:[0x3002], DX (01 16 02 30)
    a.b(0x01); a.b(0x16); a.w(0x3002);
    a.b(0x61); // POPA
    a.b(0xCF); // IRET

    // Register INT 0x21 in real-mode IVT (0x0000:0x0084)
    c.write16(0x0000, 0x21 * 4, int21Off);
    c.write16(0x0000, 0x21 * 4 + 2, SEG_CODE);

    // -------------------------------------------------------------------------
    // 3. Assemble Main Real-Mode Program @ CS:0x0100
    // -------------------------------------------------------------------------
    a.off = 0x0100;

    // Initialize segments DS=0x1000, ES=0x2000, SS=0x3000, SP=0xFF00
    a.b(0xB8); a.w(SEG_DATA); a.b(0x8E); a.b(0xD8); // MOV AX, 0x1000; MOV DS, AX
    a.b(0xB8); a.w(SEG_XTRA); a.b(0x8E); a.b(0xC0); // MOV AX, 0x2000; MOV ES, AX
    a.b(0xB8); a.w(SEG_STAK); a.b(0x8E); a.b(0xD0); // MOV AX, 0x3000; MOV SS, AX
    a.b(0xBC); a.w(0xFF00);                          // MOV SP, 0xFF00

    // =========================================================================
    // STAGE 1: Multi-Segment REP String Engine (STOSW, MOVSW, STD MOVSB,
    //          REPNZ SCASB, REPZ CMPSB, ES:/DS: XLAT + ModR/M disp8/disp16)
    // =========================================================================
    // Run 12 outer passes of REP string transformations across DS <-> ES
    a.b(0x68); a.w(12); // PUSH 12 (outer pass counter on SS:SP)
    ushort strPassLbl = a.off;

    // 1a) CLD; MOV AX, 0x5A3C; MOV DI, 0x0000; MOV CX, 1024; REP STOSW (fill 2KB in ES:0x0000)
    a.b(0xFC);
    a.b(0xB8); a.w(0x5A3C);
    a.b(0xBF); a.w(0x0000);
    a.b(0xB9); a.w(1024);
    a.b(0xF3); a.b(0xAB); // REP STOSW

    // 1b) CLD; MOV SI, 0x0200; MOV DI, 0x0000; MOV CX, 1024; REP MOVSW (DS:0200 -> ES:0000)
    a.b(0xBE); a.w(0x0200);
    a.b(0xBF); a.w(0x0000);
    a.b(0xB9); a.w(1024);
    a.b(0xF3); a.b(0xA5); // REP MOVSW

    // 1c) Reverse copy with Direction Flag set!
    //     STD; MOV SI, 0x09FF; MOV DI, 0x17FF; MOV CX, 2048; REP MOVSB (DS:09FF..0200 -> ES:17FF..1000)
    a.b(0xFD); // STD
    a.b(0xBE); a.w(0x09FF);
    a.b(0xBF); a.w(0x17FF);
    a.b(0xB9); a.w(2048);
    a.b(0xF3); a.b(0xA4); // REP MOVSB
    a.b(0xFC); // CLD

    // 1d) Verify DS:0200 == ES:0000 via REPZ CMPSB (2048 bytes)
    a.b(0xBE); a.w(0x0200);
    a.b(0xBF); a.w(0x0000);
    a.b(0xB9); a.w(2048);
    a.b(0xF3); a.b(0xA6); // REPZ CMPSB
    // Store remaining CX (should be 0!) into DS:[0x3010]
    a.b(0x01); a.b(0x0E); a.w(0x3010); // ADD DS:[0x3010], CX

    // 1e) Scan ES:0000 for 0xFE needle via REPNZ SCASB!
    a.b(0xB0); a.b(0xFE);   // MOV AL, 0xFE
    a.b(0xBF); a.w(0x0000); // MOV DI, 0x0000
    a.b(0xB9); a.w(2048);   // MOV CX, 2048
    a.b(0xF2); a.b(0xAE);   // REPNZ SCASB
    // Accumulate found position DI into DS:[0x3012]
    a.b(0x01); a.b(0x3E); a.w(0x3012); // ADD DS:[0x3012], DI

    // 1f) Segment-overridden ES: XLAT + ModR/M [BX+SI+disp8] transform over 512 bytes of ES:0000
    //     BX = 0x0000 (S-box in DS:0000), SI = 0, CX = 512
    a.b(0xBB); a.w(0x0000);
    a.b(0xBE); a.w(0x0000);
    a.b(0xB9); a.w(512);
    ushort xlatLoop = a.off;
    // MOV AL, ES:[BX+SI+0] -> 26 8A 00
    a.b(0x26); a.b(0x8A); a.b(0x00);
    // XLAT (DS:[BX+AL]) -> D7
    a.b(0xD7);
    // XOR AL, ES:[BX+SI+4] -> 26 32 40 04 (ModR/M disp8!)
    a.b(0x26); a.b(0x32); a.b(0x40); a.b(0x04);
    // MOV ES:[BX+SI+0x0800], AL -> 26 88 80 00 08 (ModR/M disp16!)
    a.b(0x26); a.b(0x88); a.b(0x80); a.w(0x0800);
    // INC SI (46); LOOP xlatLoop (E2 rel8)
    a.b(0x46);
    a.b(0xE2); ushort pXlat = a.off; a.b(0);
    a.patchRel8(pXlat, xlatLoop);

    // Copy transformed ES:0800 back into DS:0200 using ES: segment override on MOVSW?
    // Even better: swap DS/ES briefly via PUSH DS; PUSH ES; POP DS; POP ES; REP MOVSW; restore!
    a.b(0x1E); a.b(0x06); a.b(0x1F); a.b(0x07); // PUSH DS; PUSH ES; POP DS; POP ES
    a.b(0xBE); a.w(0x0800);
    a.b(0xBF); a.w(0x0200);
    a.b(0xB9); a.w(256);
    a.b(0xF3); a.b(0xA5); // REP MOVSW (256 words)
    a.b(0x1E); a.b(0x06); a.b(0x1F); a.b(0x07); // restore DS/ES!

    // Call INT 0x21 once per pass!
    a.b(0x8B); a.b(0x06); a.w(0x3012); // MOV AX, DS:[0x3012]
    a.b(0xCD); a.b(0x21);              // INT 0x21

    // Decrement outer pass counter on stack: POP CX; DEC CX; PUSH CX; JNZ strPassLbl
    a.b(0x59); // POP CX
    a.b(0x49); // DEC CX
    a.b(0x51); // PUSH CX
    a.b(0x75); ushort pStrSkip = a.off; a.b(0);
    a.b(0xEB); ushort pStrDone = a.off; a.b(0);
    a.patchRel8(pStrSkip, a.off);
    a.b(0xE9); ushort pStrBack = a.off; a.w(0);
    a.patchRel16(pStrBack, strPassLbl);
    a.patchRel8(pStrDone, a.off);
    a.b(0x59); // POP CX (cleanup)

    // =========================================================================
    // STAGE 2: Full BCD & ASCII Decimal Arithmetic (DAA, DAS, AAA, AAS, AAM, AAD)
    // =========================================================================
    // 2a) 24 rounds of 8-byte packed BCD add (ADC + DAA) and sub (SBB + DAS)
    //     across 256 accounts in DS:1000 and DS:1800
    a.b(0xBA); a.w(24); // MOV DX, 24 (outer rounds)
    ushort bcdRoundLbl = a.off;
    a.b(0xBE); a.w(0x1000); // SI = balances
    a.b(0xBF); a.w(0x1800); // DI = deltas
    a.b(0xBB); a.w(256);    // BX = 256 accounts

    ushort bcdAcctLbl = a.off;
    a.b(0xF8); // CLC
    a.b(0xB9); a.w(8); // CX = 8 bytes
    // TEST BL, 1 (F6 C3 01); JNZ do_das
    a.b(0xF6); a.b(0xC3); a.b(0x01);
    a.b(0x75); ushort pDoDas = a.off; a.b(0);

    // Packed BCD Add loop: MOV AL,[SI]; ADC AL,[DI]; DAA; MOV [SI],AL; INC SI; INC DI; LOOP
    ushort daaLoop = a.off;
    a.b(0x8A); a.b(0x04); // MOV AL, [SI]
    a.b(0x12); a.b(0x05); // ADC AL, [DI]
    a.b(0x27);            // DAA
    a.b(0x88); a.b(0x04); // MOV [SI], AL
    a.b(0x46); a.b(0x47); // INC SI; INC DI
    a.b(0xE2); ushort pDaa = a.off; a.b(0);
    a.patchRel8(pDaa, daaLoop);
    a.b(0xEB); ushort pBcdNext = a.off; a.b(0);

    // Packed BCD Sub loop: MOV AL,[SI]; SBB AL,[DI]; DAS; MOV [SI],AL; INC SI; INC DI; LOOP
    a.patchRel8(pDoDas, a.off);
    ushort dasLoop = a.off;
    a.b(0x8A); a.b(0x04); // MOV AL, [SI]
    a.b(0x1A); a.b(0x05); // SBB AL, [DI]
    a.b(0x2F);            // DAS
    a.b(0x88); a.b(0x04); // MOV [SI], AL
    a.b(0x46); a.b(0x47); // INC SI; INC DI
    a.b(0xE2); ushort pDas = a.off; a.b(0);
    a.patchRel8(pDas, dasLoop);

    a.patchRel8(pBcdNext, a.off);
    a.b(0x4B); // DEC BX
    a.b(0x75); ushort pBcdAcct = a.off; a.b(0);
    a.patchRel8(pBcdAcct, bcdAcctLbl);
    a.b(0x4A); // DEC DX
    a.b(0x75); ushort pBcdRnd = a.off; a.b(0);
    a.patchRel8(pBcdRnd, bcdRoundLbl);

    // 2b) Unpacked ASCII decimal multiply/divide & adjust loop (AAA, AAS, AAM, AAD)
    //     Runs 512 iterations computing decimal digits & folding into ES:0x3000
    a.b(0xBF); a.w(0x3000); // DI = ES:3000
    a.b(0xB9); a.w(512);    // CX = 512
    a.b(0x31); a.b(0xDB);   // XOR BX, BX (accumulator)
    ushort asciiLoop = a.off;
    // AL = (CL & 7) + 2; DL = (CL & 15) + 1; MUL DL -> AX (binary product <= 144)
    a.b(0x88); a.b(0xC8); // MOV AL, CL
    a.b(0x24); a.b(0x07); // AND AL, 7
    a.b(0x04); a.b(0x02); // ADD AL, 2
    a.b(0x88); a.b(0xCA); // MOV DL, CL
    a.b(0x80); a.b(0xE2); a.b(0x09); // AND DL, 9
    a.b(0x80); a.b(0xC2); a.b(0x01); // ADD DL, 1
    a.b(0xF6); a.b(0xE2); // MUL DL
    a.b(0xD4); a.b(0x0A); // AAM 10 -> AH=tens, AL=ones!
    a.b(0x04); a.b(0x07); // ADD AL, 7
    a.b(0x37);            // AAA -> adjusts AL/AH!
    a.b(0x2C); a.b(0x03); // SUB AL, 3
    a.b(0x3F);            // AAS -> adjusts AL/AH!
    a.b(0xD5); a.b(0x0A); // AAD 10 -> converts unpacked AH:AL back to binary AL!
    a.b(0x26); a.b(0x88); a.b(0x05); // MOV ES:[DI], AL
    a.b(0x47);            // INC DI
    a.b(0x01); a.b(0xC3); // ADD BX, AX
    a.b(0xE2); ushort pAsc = a.off; a.b(0);
    a.patchRel8(pAsc, asciiLoop);
    // Store BX into DS:[0x3014]
    a.b(0x89); a.b(0x1E); a.w(0x3014);

    // =========================================================================
    // STAGE 3: NEC V30 Subroutine Kernel (ENTER/LEAVE, PUSHA/POPA, SS:[BP-d8],
    //          IMUL r16,r/m16,imm8, SHL/ROR imm8, IDIV, INT 0x21)
    // =========================================================================
    // Call dsp_v30(DS:0x2000, count=1024) 8 times!
    a.b(0xB9); a.w(8); // CX = 8 rounds
    ushort dspCallLoop = a.off;
    a.b(0x51); // PUSH CX
    a.b(0xE8); ushort pCallDsp = a.off; a.w(0); // CALL dsp_v30 (patched below)
    a.b(0xCD); a.b(0x21); // INT 0x21
    a.b(0x59); // POP CX
    a.b(0xE2); ushort pDspRnd = a.off; a.b(0);
    a.patchRel8(pDspRnd, dspCallLoop);

    // Clean HLT!
    a.b(0xF4); // HLT

    // -------------------------------------------------------------------------
    // 4. Subroutine: dsp_v30 @ next offset
    //    Uses ENTER 8,0 / LEAVE, PUSHA/POPA, stack-frame [BP-2]/[BP-4] (default SS:!),
    //    DS:[BX+SI], IMUL imm8, ROR imm8, CWD + IDIV!
    // -------------------------------------------------------------------------
    ushort dspFnOff = a.off;
    a.patchRel16(pCallDsp, dspFnOff);

    a.b(0xC8); a.w(8); a.b(0); // ENTER 8, 0
    a.b(0x60);                 // PUSHA
    // [BP-2] = 0x1357, [BP-4] = 0x2468 (ModR/M default SS: segment!)
    a.b(0xC7); a.b(0x46); a.b(0xFE); a.w(0x1357); // MOV word ptr [BP-2], 0x1357
    a.b(0xC7); a.b(0x46); a.b(0xFC); a.w(0x2468); // MOV word ptr [BP-4], 0x2468

    a.b(0xBB); a.w(0x2000); // BX = 0x2000 (array base in DS)
    a.b(0x31); a.b(0xF6);   // XOR SI, SI
    a.b(0xB9); a.w(1024);   // CX = 1024 words

    ushort dspLoop = a.off;
    // AX = DS:[BX+SI] (8B 00)
    a.b(0x8B); a.b(0x00);
    // IMUL AX, AX, 29 (6B C0 1D)
    a.b(0x6B); a.b(0xC0); a.b(29);
    // ADD AX, [BP-2] (03 46 FE -> default SS!)
    a.b(0x03); a.b(0x46); a.b(0xFE);
    // ROR AX, 3 (C1 C8 03)
    a.b(0xC1); a.b(0xC8); a.b(3);
    // XOR AX, [BP-4] (33 46 FC)
    a.b(0x33); a.b(0x46); a.b(0xFC);
    // Store back to DS:[BX+SI] (89 00) and update [BP-2], [BP-4]
    a.b(0x89); a.b(0x00);
    a.b(0x01); a.b(0x46); a.b(0xFE); // ADD [BP-2], AX
    a.b(0x31); a.b(0x46); a.b(0xFC); // XOR [BP-4], AX
    // Signed divide AX by 17 via CWD + MOV DI, 17 + IDIV DI
    a.b(0x99);                       // CWD
    a.b(0xBF); a.w(17);              // MOV DI, 17
    a.b(0xF7); a.b(0xFF);            // IDIV DI (AX=quot, DX=rem)
    a.b(0x01); a.b(0x56); a.b(0xFC); // ADD [BP-4], DX
    // SI += 2 (83 C6 02); LOOP dspLoop
    a.b(0x83); a.b(0xC6); a.b(0x02);
    a.b(0xE2); ushort pDspL = a.off; a.b(0);
    a.patchRel8(pDspL, dspLoop);

    // Fold final frame locals [BP-2] and [BP-4] into DS:[0x3016..0x3018]
    a.b(0x8B); a.b(0x46); a.b(0xFE); // MOV AX, [BP-2]
    a.b(0x01); a.b(0x06); a.w(0x3016); // ADD DS:[0x3016], AX
    a.b(0x8B); a.b(0x46); a.b(0xFC); // MOV AX, [BP-4]
    a.b(0x31); a.b(0x06); a.w(0x3018); // XOR DS:[0x3018], AX

    a.b(0x61); // POPA
    a.b(0xC9); // LEAVE
    a.b(0xC3); // RET

    // Start execution at CS:IP = 0x0800:0x0100
    c.segs[SEG_CS] = SEG_CODE;
    c.ip = 0x0100;
}
