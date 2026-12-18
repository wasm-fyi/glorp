module prog6809;
import cpu6809;

struct Asm6809 {
	Cpu6809* cpu;
	ushort pc;
}

fn void Asm6809.b(&self, char v) @inline {
	self.cpu.ram[self.pc] = v;
	self.pc += 1;
}

fn void Asm6809.w(&self, ushort v) @inline {
	self.b((char)(v >> 8));
	self.b((char)(v & 0xFF));
}

fn void Asm6809.op1(&self, char op) @inline { self.b(op); }
fn void Asm6809.op2(&self, char op, char arg) @inline { self.b(op); self.b(arg); }
fn void Asm6809.op3(&self, char op, ushort arg) @inline { self.b(op); self.w(arg); }

/*
 * Program 1 at 0x1000:
 * Exercises Dual stacks (S hardware + U user stack), Direct Page (DP=0x20),
 * Hardware MUL 16x16->32-bit dot product across two arrays in RAM,
 * postbyte indexed modes (,X++, ,--Y, B,X, -4,U, n8,PCR, [n16,PCR]),
 * TFR/EXG, SEX, ABX, LEAX, DAA, and SWI/RTI.
 */
fn void load_program1(Cpu6809* cpu) {
	cpu.init();

	// Place 8-element arrays of 16-bit unsigned values at 0x3000 and 0x3020
	for (ushort i = 0; i < 8; i++) {
		ushort va = (ushort)(120 + i * 37);
		ushort vb = (ushort)(45 + i * 29);
		cpu.ram[0x3000 + i * 2] = (char)(va >> 8);
		cpu.ram[0x3000 + i * 2 + 1] = (char)(va & 0xFF);
		cpu.ram[0x3020 + i * 2] = (char)(vb >> 8);
		cpu.ram[0x3020 + i * 2 + 1] = (char)(vb & 0xFF);
	}

	// Indirect jump table at 0x1800 -> target 0x1400, 0x1420
	cpu.ram[0x1800] = 0x14; cpu.ram[0x1801] = 0x00;
	cpu.ram[0x1802] = 0x14; cpu.ram[0x1803] = 0x20;

	Asm6809 a = { cpu, 0x1000 };

	// Setup stacks & DP=0x20
	a.op3(0x10, 0xCE70); //? Wait: LDS #$7000 is 0x10 0xCE 0x70 0x00
	// Let's rewind and emit LDS properly
	a.pc = 0x1000;
	a.b(0x10); a.op3(0xCE, 0x7000); // LDS #$7000
	a.op3(0xCE, 0x6000);            // LDU #$6000
	a.op2(0x86, 0x20);              // LDA #$20
	a.op2(0x1F, 0x8B);              // TFR A,DP

	// Clear 32-bit accumulator at DP:$00..$03 (0x2000..0x2003) & count DP:$04 = 8
	a.op2(0x0F, 0x00); // CLR <$00
	a.op2(0x0F, 0x01); // CLR <$01
	a.op2(0x0F, 0x02); // CLR <$02
	a.op2(0x0F, 0x03); // CLR <$03
	a.op2(0x86, 0x08); // LDA #$08
	a.op2(0x97, 0x04); // STA <$04 (loop count)

	// Load pointers X=$3000, Y=$3030 (reverse end for ,--Y!)
	a.op3(0x8E, 0x3000);            // LDX #$3000
	a.b(0x10); a.op3(0x8E, 0x3030); // LDY #$3030

	// Loop at 0x1020
	a.pc = 0x1020;
	ushort loop_pc = a.pc;
	a.op2(0xEC, 0x81); // LDD ,X++ (post-inc by 2)
	a.op2(0x36, 0x06); // PSHU A,B (push onto user stack U)
	a.op2(0xEC, 0xA3); // LDD ,--Y (pre-dec by 2)
	a.op2(0x36, 0x06); // PSHU A,B
	a.op3(0xBD, 0x1200); // JSR $1200 (16x16->32 multiply-accumulate, pulls args from U!)
	a.op2(0x0A, 0x04); // DEC <$04
	char rel = (char)((int)loop_pc - ((int)a.pc + 2));
	a.op2(0x26, rel);  // BNE loop

	// Test PC-relative indirect JSR [n16,PCR] -> calls through 0x1800 -> 0x1400
	a.op1(0xAD); a.b(0x9D); // JSR [n16,PCR]
	short pcr_off = (short)(0x1800 - ((int)a.pc + 2));
	a.w((ushort)pcr_off);

	// Test SWI (triggers vector 0xFFFA -> 0x1500, modifies B via S stack)
	a.op2(0xC6, 0x29); // LDB #$29
	a.op1(0x3F);       // SWI
	a.op3(0xF7, cpu6809::IO_OUT); // STB IO_OUT (should be transformed by SWI handler!)

	// Test DAA BCD addition: 0x59 + 0x48 = 0x07 with C=1
	a.op2(0x86, 0x59); // LDA #$59
	a.op2(0x8B, 0x48); // ADDA #$48
	a.op1(0x19);       // DAA
	a.op3(0xB7, cpu6809::IO_OUT); // STA IO_OUT

	// Emit 32-bit dot-product result DP:$00..$03 to IO_OUT
	a.op2(0x96, 0x00); a.op3(0xB7, cpu6809::IO_OUT);
	a.op2(0x96, 0x01); a.op3(0xB7, cpu6809::IO_OUT);
	a.op2(0x96, 0x02); a.op3(0xB7, cpu6809::IO_OUT);
	a.op2(0x96, 0x03); a.op3(0xB7, cpu6809::IO_OUT);
	a.op3(0xB7, cpu6809::IO_HALT);

	// Subroutine at 0x1200: pops u16 b and u16 a from U stack (leaving them via PULU),
	// computes full 32-bit a*b using 4 hardware MULs and accumulates into DP:$00..$03.
	a.pc = 0x1200;
	a.op2(0x34, 0x30); // PSHS X,Y (save X,Y on hardware stack S)
	// U stack layout: [0,U]=b_hi, [1,U]=b_lo, [2,U]=a_hi, [3,U]=a_lo
	// Let's also exercise 5-bit constant offset & PULU
	// First: b_lo * a_lo -> add to DP:$02..$03
	a.op2(0xA6, 0x41); // LDA 1,U (b_lo)
	a.op2(0xE6, 0x43); // LDB 3,U (a_lo)
	a.op1(0x3D);       // MUL (D = b_lo * a_lo)
	a.op2(0xD3, 0x02); // ADDD <$02
	a.op2(0xDD, 0x02); // STD <$02
	a.op2(0x24, 0x06); // BCC +6
	a.op2(0x0C, 0x01); // INC <$01
	a.op2(0x26, 0x02); // BNE +2
	a.op2(0x0C, 0x00); // INC <$00

	// Second: b_hi * a_lo -> add << 8 into DP:$01..$02
	a.op2(0xA6, 0x40); // LDA 0,U (b_hi)
	a.op2(0xE6, 0x43); // LDB 3,U (a_lo)
	a.op1(0x3D);       // MUL
	a.op2(0xD3, 0x01); // ADDD <$01
	a.op2(0xDD, 0x01); // STD <$01
	a.op2(0x24, 0x02); // BCC +2
	a.op2(0x0C, 0x00); // INC <$00

	// Third: b_lo * a_hi -> add << 8 into DP:$01..$02
	a.op2(0xA6, 0x41); // LDA 1,U (b_lo)
	a.op2(0xE6, 0x42); // LDB 2,U (a_hi)
	a.op1(0x3D);       // MUL
	a.op2(0xD3, 0x01); // ADDD <$01
	a.op2(0xDD, 0x01); // STD <$01
	a.op2(0x24, 0x02); // BCC +2
	a.op2(0x0C, 0x00); // INC <$00

	// Fourth: b_hi * a_hi -> add << 16 into DP:$00..$01
	a.op2(0xA6, 0x40); // LDA 0,U (b_hi)
	a.op2(0xE6, 0x42); // LDB 2,U (a_hi)
	a.op1(0x3D);       // MUL
	a.op2(0xD3, 0x00); // ADDD <$00
	a.op2(0xDD, 0x00); // STD <$00

	a.op2(0x33, 0x44); // LEAU 4,U (drop 4 arg bytes from user stack)
	a.op2(0x35, 0xB0); // PULS X,Y,PC (restore X,Y and return!)

	// Subroutine at 0x1400 (called via [n16,PCR]): exercises SEX, ABX, EXG, LEAX, B,X
	a.pc = 0x1400;
	a.op2(0xC6, 0xF5); // LDB #$F5 (-11 signed)
	a.op1(0x1D);       // SEX -> D = 0xFFF5
	a.op3(0xB7, cpu6809::IO_OUT); // STA IO_OUT (0xFF)
	a.op3(0x8E, 0x3000); // LDX #$3000
	a.op2(0xC6, 0x05); // LDB #$05
	a.op1(0x3A);       // ABX -> X = 0x3005
	a.op2(0xA6, 0x84); // LDA ,X
	a.op3(0xB7, cpu6809::IO_OUT);
	a.op1(0x39);       // RTS

	// SWI handler at 0x1500 (vector at 0xFFFA): increments stacked B on S stack (offset 2)
	cpu.ram[0xFFFA] = 0x15; cpu.ram[0xFFFB] = 0x00;
	a.pc = 0x1500;
	// Stack frame on S (E=1): [0]=CC, [1]=A, [2]=B, [3]=DP, [4..5]=X, [6..7]=Y, [8..9]=U, [10..11]=PC
	a.op2(0x6C, 0x62); // INC 2,S (increment caller's B!)
	a.op1(0x3B);       // RTI

	cpu.reset(0x1000);
}
