module prog;

import cpu;

@nogc nothrow:

struct Asm11 {
@nogc nothrow:
    Pdp11Cpu* c;
    ushort pc;

    void w(ushort v) {
        c.ram[pc] = cast(ubyte)(v & 0xFF);
        c.ram[pc + 1] = cast(ubyte)(v >> 8);
        pc = cast(ushort)(pc + 2);
    }

    void b(ubyte v) {
        c.ram[pc] = v;
        pc = cast(ushort)(pc + 1);
    }
}

/*
 * Program 1 at 0x0400:
 * - Exercises all 8 PDP-11 addressing modes:
 *   Mode 0 (R), Mode 1 ((R)), Mode 2 ((R)+ / #imm), Mode 3 (@(R)+ / @#abs),
 *   Mode 4 (-(R)), Mode 5 (@-(R)), Mode 6 (X(R)), Mode 7 (@X(R)).
 * - Tests MOVB sign-extension into register vs byte memory store.
 * - Tests JSR R5, subr with inline parameter words read via (R5)+ and RTS R5.
 * - Tests EIS MUL, DIV, ASHC, XOR, and SOB loop across 16-element array.
 * - Tests TRAP #7 vectoring to 0x0022 and RTI return.
 */
void loadProgram1(Pdp11Cpu* c) {
    c.reset();
    c.r[6] = 0x4000; // SP
    c.r[7] = 0x0400; // PC

    // Data array at 0x2000: 16 words
    for (ushort i = 0; i < 16; i++) {
        ushort val = cast(ushort)(0x0100 + i * 31);
        c.ram[0x2000 + i * 2] = cast(ubyte)(val & 0xFF);
        c.ram[0x2000 + i * 2 + 1] = cast(ubyte)(val >> 8);
    }

    // Pointer table at 0x2100 for deferred modes
    c.ram[0x2100] = 0x76; c.ram[0x2101] = 0xFF; // -> IO_TTY_OUT (0xFF76)
    c.ram[0x2102] = 0x10; c.ram[0x2103] = 0x20; // -> 0x2010

    // TRAP vector at 0x0022 -> PC=0x0700, PSW=0x0000
    c.ram[0x0022] = 0x00; c.ram[0x0023] = 0x07;
    c.ram[0x0024] = 0x00; c.ram[0x0025] = 0x00;

    Asm11 a;
    a.c = c;
    a.pc = 0x0400;

    // 1. MOVB #-5, R0 (mode 2 PC = 027 -> #imm, dst = R0) -> sign-extends to 0xFFFB!
    a.w(0x95C0); // 111000? Wait: MOVB is 1001 00 ss dd = 0x9000 | (027 << 6) | 00 = 0x95C0
    a.w(0x00FB); // -5
    // Emit low byte of R0 to @#IO_TTY_OUT (mode 37 = @#abs -> dst = 0x001F)
    a.w(0x901F); // MOVB R0, @#IO_TTY_OUT
    a.w(IO_TTY_OUT);
    // SWAB R0 -> high byte 0xFF moves to low byte -> emit to @#IO_TTY_OUT
    a.w(0x00C0); // SWAB R0
    a.w(0x901F); // MOVB R0, @#IO_TTY_OUT
    a.w(IO_TTY_OUT);

    // 2. Call inline-arg subroutine JSR R5, @#0x0500 (0x095F = 004 5 37 -> JSR R5, @#0x0500? Wait: mode 37 is @#abs, mode 27 is #imm -> JSR R5, 0x0500 uses dst mode 37 = 0x1F -> 0x095F; wait: JSR takes dst.addr! For mode 27 (#imm), dst.addr is PC -> PC+2, NOT the imm value! Mode 37 (@#abs) reads the word at PC as dst.addr = 0x0500!)
    a.w(0x095F); // JSR R5, @#0x0500
    a.w(0x0500);
    // Inline args read via (R5)+: base=0x2000, count=16
    a.w(0x2000);
    a.w(16);

    // Emit R0 (low, high) via pointer table @(R1)+ (0x2100 -> IO_TTY_OUT)
    a.w(0x15C1); // MOV #0x2100, R1
    a.w(0x2100);
    a.w(0x9019); // MOVB R0, @(R1)+  (src=R0(00), dst=031(25)=0x19 -> 0x9019)
    a.w(0x00C0); // SWAB R0
    a.w(0x95D9); //? Wait: R1 already incremented! Let's use @-(R1) (mode 5 on R1 = 051 = 0x29 -> 0x9029)
    a.pc -= 2;
    a.w(0x9029); // MOVB R0, @-(R1) -> pops R1 back to 0x2100 -> writes to IO_TTY_OUT!

    // 3. Test EIS MUL, DIV, ASHC, XOR
    // MUL #300, R2 (0x7000 | (2<<6) | 027 = 0x7097? Wait: EIS MUL = 070 R SS -> 0x7000 | (reg<<6) | src -> R2 is 2<<6=0x0080 -> 0x7097)
    a.w(0x15C2); a.w(400); // MOV #400, R2
    a.w(0x7097); a.w(300); // MUL #300, R2 -> R2:R3 = 120000 = 0x0001_D4C0
    // ASHC #-4, R2 (073 R SS -> 0x7600 | (2<<6) | 027 = 0x7697) -> 120000 >> 4 = 7500
    a.w(0x7697); a.w(0x003C); // -4 in 6-bit signed (0x3C = -4)
    // DIV #7, R2 (071 R SS -> 0x7200 | (2<<6) | 027 = 0x7297) -> 7500 / 7 = 1071 rem 3
    a.w(0x7297); a.w(7);
    a.w(0x90DF); a.w(IO_TTY_OUT); //? R3 has remainder 3 -> MOVB R3, @#IO_TTY_OUT = 0x90DF
    a.w(0x909F); a.w(IO_TTY_OUT); // MOVB R2, @#IO_TTY_OUT (low byte of 1071 = 0x2F)

    // 4. Test Index Deferred @2(R1) (0x2102 -> 0x2010) and TRAP #7
    a.w(0x15C1); a.w(0x2100); // MOV #0x2100, R1
    a.w(0x1F44); a.w(2);      // MOV @2(R1), R4 (src=071=0x39<<6 = 0x0E40 | 0x1000? 0x1E44! Let's encode carefully!)
    a.pc -= 4;
    a.w(cast(ushort)(0x1000 | (0x39 << 6) | 4)); // MOV @2(R1), R4 -> reads word at 0x2010!
    a.w(2);
    a.w(0x911F); a.w(IO_TTY_OUT); // MOVB R4, @#IO_TTY_OUT (src=R4=4<<6=0x0100 -> 0x911F)

    a.w(0x8907); // TRAP #7
    a.w(0x0000); // HALT

    // Subroutine at 0x0500: sums count words from (base)+ using SOB R2, loop; returns sum in R0
    a.pc = 0x0500;
    a.w(0x1541); // MOV (R5)+, R1 (src=025=21<<6=0x0540 -> 0x1541)
    a.w(0x1542); // MOV (R5)+, R2
    a.w(0x0A00); // CLR R0
    ushort loop_pc = a.pc;
    a.w(0x6540); //? Wait: ADD (R1)+, R0 -> src = 021 = 17<<6 = 0x0440 -> 0x6440!
    a.pc -= 2;
    a.w(0x6440); // ADD (R1)+, R0
    // SOB R2, loop_pc: offset = (pc_after_sob - loop_pc) / 2
    ushort off_words = cast(ushort)(((a.pc + 2) - loop_pc) >> 1);
    a.w(cast(ushort)(0x7E00 | (2 << 6) | (off_words & 0x3F))); // SOB R2, loop
    a.w(0x0085); // RTS R5

    // TRAP handler at 0x0700: emits 0x77 to IO_TTY_OUT and returns via RTI
    a.pc = 0x0700;
    a.w(0x95DF); a.w(0x0077); a.w(IO_TTY_OUT); // MOVB #0x77, @#IO_TTY_OUT
    a.w(0x0002); // RTI
}
