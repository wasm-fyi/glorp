module firmware;

import mcs51;

struct CodeAsm {
    Mcs51* m;
    ushort pos;
}

fn void CodeAsm.emit(&self, char b) @inline
{
    self.m.code[self.pos++] = b;
}

fn void CodeAsm.emit16(&self, ushort v) @inline
{
    self.m.code[self.pos++] = (char)(v >> 8);
    self.m.code[self.pos++] = (char)(v & 0xFF);
}

fn void load_firmware(Mcs51* m)
{
    // Lookup table at 0x0500 in Code ROM
    for (int i = 0; i < 32; i++)
    {
        m.code[0x0500 + i] = (char)((i * 37 + 0x11) & 0xFF);
    }

    // Reset vector at 0x0000 -> LJMP 0x0100
    {
        CodeAsm a = { m, 0x0000 };
        a.emit(0x02); a.emit16(0x0100);
    }

    // Timer 0 ISR at 0x000B: increment IRAM 0x40, toggle P1.0 (bit 0x90), RETI
    {
        CodeAsm a = { m, 0x000B };
        a.emit(0x05); a.emit(0x40); // INC 0x40
        a.emit(0xB2); a.emit(0x90); // CPL P1.0
        a.emit(0x32);               // RETI
    }

    // Timer 1 ISR at 0x001B: reload TH1=0xFF, TL1=0xC0, increment IRAM 0x41, RETI
    {
        CodeAsm a = { m, 0x001B };
        a.emit(0x75); a.emit(mcs51::SFR_TH1); a.emit(0xFF); // MOV TH1, #0xFF
        a.emit(0x75); a.emit(mcs51::SFR_TL1); a.emit(0xC0); // MOV TL1, #0xC0
        a.emit(0x05); a.emit(0x41);                         // INC 0x41
        a.emit(0x32);                                       // RETI
    }

    // Helper subroutine at 0x0300: 16-bit fixed-point mix using MUL AB + DIV AB + DA A
    {
        CodeAsm a = { m, 0x0300 };
        a.emit(0x75); a.emit(mcs51::SFR_B); a.emit(0x0D); // MOV B, #13
        a.emit(0xA4); // MUL AB -> B:A
        a.emit(0x25); a.emit(mcs51::SFR_B); // ADD A, B
        a.emit(0x75); a.emit(mcs51::SFR_B); a.emit(0x07); // MOV B, #7
        a.emit(0x84); // DIV AB -> A=quot, B=rem
        a.emit(0xD4); // DA A
        a.emit(0x22); // RET
    }

    // Main program at 0x0100
    {
        CodeAsm a = { m, 0x0100 };
        // 1. Setup SP and Timer 0 (Mode 2 auto-reload) + Timer 1 (Mode 1 16-bit)
        a.emit(0x75); a.emit(mcs51::SFR_SP); a.emit(0x50);   // SP = 0x50
        a.emit(0x75); a.emit(mcs51::SFR_TMOD); a.emit(0x12); // T1=Mode1, T0=Mode2
        a.emit(0x75); a.emit(mcs51::SFR_TH0); a.emit(0xE0);  // T0 reload 0xE0 (overflows every 32 cycles)
        a.emit(0x75); a.emit(mcs51::SFR_TL0); a.emit(0xE0);
        a.emit(0x75); a.emit(mcs51::SFR_TH1); a.emit(0xFF);
        a.emit(0x75); a.emit(mcs51::SFR_TL1); a.emit(0xC0);
        a.emit(0x75); a.emit(mcs51::SFR_IP); a.emit(0x08);   // PT1 = 1 (high prio)
        a.emit(0x75); a.emit(mcs51::SFR_IE); a.emit(0x8A);   // EA | ET1 | ET0
        a.emit(0xD2); a.emit(0x8C);                          // SETB TCON.4 (TR0)
        a.emit(0xD2); a.emit(0x8E);                          // SETB TCON.6 (TR1)

        // 2. Exercise all 4 register banks (PSW bits 4:3)
        for (int bank = 0; bank < 4; bank++)
        {
            a.emit(0x75); a.emit(mcs51::SFR_PSW); a.emit((char)(bank << 3));
            a.emit(0x78); a.emit((char)(0x11 + bank * 7)); // MOV R0, #imm
            a.emit(0x79); a.emit((char)(0x23 + bank * 5)); // MOV R1, #imm
            a.emit(0xE8); // MOV A, R0
            a.emit(0x29); // ADD A, R1
            a.emit(0xFA); // MOV R2, A
        }
        // Return to Bank 0
        a.emit(0x75); a.emit(mcs51::SFR_PSW); a.emit(0x00);

        // 3. Bit-addressable IRAM (0x20..0x2F -> bits 0x00..0x7F) & bit logic
        a.emit(0x75); a.emit(0x20); a.emit(0xAA); // IRAM[0x20] = 0xAA
        a.emit(0xD2); a.emit(0x00);               // SETB 0x00 (bit 0 of 0x20 -> 0xAB)
        a.emit(0xA2); a.emit(0x01);               // MOV C, 0x01 (1)
        a.emit(0x82); a.emit(0x03);               // ANL C, 0x03 (1)
        a.emit(0x92); a.emit(0x08);               // MOV 0x08, C (bit 0 of 0x21)
        a.emit(0x10); a.emit(0x00); a.emit(0x02); // JBC 0x00, +2 (clears bit 0, jumps +2)
        a.emit(0x00); a.emit(0x00);               // skipped NOPs

        // 4. Loop over 32-entry table in Code ROM (MOVC A, @A+DPTR), transform via LCALL 0x0300,
        //    and store into XDATA[0x0200 + i] via MOVX @DPTR, A
        a.emit(0x78); a.emit(0x00); // MOV R0, #0 (index)
        a.emit(0x79); a.emit(0x20); // MOV R1, #32 (count)
        // loop @ a.pos:
        a.emit(0x90); a.emit16(0x0500); // MOV DPTR, #0x0500
        a.emit(0xE8);                   // MOV A, R0
        a.emit(0x93);                   // MOVC A, @A+DPTR
        a.emit(0x12); a.emit16(0x0300); // LCALL 0x0300
        a.emit(0xF5); a.emit(0x30);     // MOV 0x30, A
        a.emit(0x75); a.emit(mcs51::SFR_DPH); a.emit(0x02); // DPH = 0x02
        a.emit(0x88); a.emit(mcs51::SFR_DPL);               // MOV DPL, R0
        a.emit(0xE5); a.emit(0x30);     // MOV A, 0x30
        a.emit(0xF0);                   // MOVX @DPTR, A
        a.emit(0x08);                   // INC R0
        a.emit(0xD9); a.emit(0xEA);     // DJNZ R1, -22 (back to MOV DPTR, #0x0500)
        // Verify DJNZ offset:
        // MOV DPTR (3) + MOV A,R0 (1) + MOVC (1) + LCALL (3) + MOV 0x30,A (2)
        // + MOV DPH,#2 (3) + MOV DPL,R0 (2) + MOV A,0x30 (2) + MOVX (1) + INC R0 (1) + DJNZ (2) = 21 bytes!
        //Wait: 21 bytes -> -21 = 0xEB! Let's fix 0xEA -> 0xEB below!

        // 5. XCHD nibble pack test on XDATA -> IRAM 0x31..0x38
        a.emit(0x7A); a.emit(0x31); // MOV R2, #0x31
        a.emit(0x7B); a.emit(0x08); // MOV R3, #8
        a.emit(0x90); a.emit16(0x0200); // MOV DPTR, #0x0200
        // xchdLoop:
        a.emit(0xE0);               // MOVX A, @DPTR (1)
        a.emit(0xD6);               // XCHD A, @R0? Wait: @R0 uses R0! Let's use R0 for IRAM ptr!
        a.emit(0xA3);               // INC DPTR
        a.emit(0xDB); a.emit(0xFB); // DJNZ R3, -5

        // Halt sentinel
        a.emit(0xA5);
    }

    // Fix exact loop offsets cleanly by overwriting the two loop sections cleanly:
    // Let's re-emit step 4 & step 5 cleanly at 0x0100 + known offset using label variables!
    CodeAsm b = { m, 0x0100 };
    b.emit(0x75); b.emit(mcs51::SFR_SP); b.emit(0x50);
    b.emit(0x75); b.emit(mcs51::SFR_TMOD); b.emit(0x12);
    b.emit(0x75); b.emit(mcs51::SFR_TH0); b.emit(0xE0);
    b.emit(0x75); b.emit(mcs51::SFR_TL0); b.emit(0xE0);
    b.emit(0x75); b.emit(mcs51::SFR_TH1); b.emit(0xFF);
    b.emit(0x75); b.emit(mcs51::SFR_TL1); b.emit(0xC0);
    b.emit(0x75); b.emit(mcs51::SFR_IP); b.emit(0x08);
    b.emit(0x75); b.emit(mcs51::SFR_IE); b.emit(0x8A);
    b.emit(0xD2); b.emit(0x8C);
    b.emit(0xD2); b.emit(0x8E);

    for (int bank = 0; bank < 4; bank++)
    {
        b.emit(0x75); b.emit(mcs51::SFR_PSW); b.emit((char)(bank << 3));
        b.emit(0x78); b.emit((char)(0x11 + bank * 7));
        b.emit(0x79); b.emit((char)(0x23 + bank * 5));
        b.emit(0xE8);
        b.emit(0x29);
        b.emit(0xFA);
    }
    b.emit(0x75); b.emit(mcs51::SFR_PSW); b.emit(0x00);

    b.emit(0x75); b.emit(0x20); b.emit(0xAA);
    b.emit(0xD2); b.emit(0x00);
    b.emit(0xA2); b.emit(0x01);
    b.emit(0x82); b.emit(0x03);
    b.emit(0x92); b.emit(0x08);
    b.emit(0x10); b.emit(0x00); b.emit(0x02);
    b.emit(0x00); b.emit(0x00);

    b.emit(0x78); b.emit(0x00); // R0 = 0
    b.emit(0x79); b.emit(0x20); // R1 = 32
    ushort loop1 = b.pos;
    b.emit(0x90); b.emit16(0x0500);
    b.emit(0xE8);
    b.emit(0x93);
    b.emit(0x12); b.emit16(0x0300);
    b.emit(0xF5); b.emit(0x30);
    b.emit(0x75); b.emit(mcs51::SFR_DPH); b.emit(0x02);
    b.emit(0x88); b.emit(mcs51::SFR_DPL);
    b.emit(0xE5); b.emit(0x30);
    b.emit(0xF0);
    b.emit(0x08);
    b.emit(0xD9); b.emit((char)((int)loop1 - (int)(b.pos + 1)));

    // Step 5: R0 = 0x31 (IRAM pointer), R1 = 8 (count), DPTR = 0x0200
    b.emit(0x78); b.emit(0x31);
    b.emit(0x79); b.emit(0x08);
    b.emit(0x90); b.emit16(0x0200);
    ushort loop2 = b.pos;
    b.emit(0xE0); // MOVX A, @DPTR
    b.emit(0xC4); // SWAP A
    b.emit(0xD6); // XCHD A, @R0
    b.emit(0xF6); // MOV @R0, A
    b.emit(0x08); // INC R0
    b.emit(0xA3); // INC DPTR
    b.emit(0xD9); b.emit((char)((int)loop2 - (int)(b.pos + 1)));

    // Step 6: JMP @A+DPTR jump table test
    b.emit(0x90); b.emit16(0x0400);
    b.emit(0x74); b.emit(0x03); // MOV A, #3
    b.emit(0x73);               // JMP @A+DPTR -> 0x0403

    CodeAsm c = { m, 0x0403 };
    c.emit(0xC3);               // CLR C
    c.emit(0x33);               // RLC A
    c.emit(0xA5);               // Halt
}
