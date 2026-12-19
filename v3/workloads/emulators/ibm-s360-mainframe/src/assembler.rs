use crate::cpu::CpuS360;

struct S360Asm<'a> {
    cpu: &'a mut CpuS360,
    pc: u32,
}

impl<'a> S360Asm<'a> {
    fn new(cpu: &'a mut CpuS360, base: u32) -> Self {
        Self { cpu, pc: base }
    }

    fn rr(&mut self, op: u8, r1: u8, r2: u8) {
        let hw = ((op as u16) << 8) | (((r1 & 15) as u16) << 4) | ((r2 & 15) as u16);
        self.cpu.write_u16(self.pc, hw);
        self.pc += 2;
    }

    fn rx(&mut self, op: u8, r1: u8, x2: u8, b2: u8, d2: u16) {
        let hw0 = ((op as u16) << 8) | (((r1 & 15) as u16) << 4) | ((x2 & 15) as u16);
        let hw1 = (((b2 & 15) as u16) << 12) | (d2 & 0x0FFF);
        self.cpu.write_u16(self.pc, hw0);
        self.cpu.write_u16(self.pc + 2, hw1);
        self.pc += 4;
    }

    fn rs(&mut self, op: u8, r1: u8, r3: u8, b2: u8, d2: u16) {
        self.rx(op, r1, r3, b2, d2);
    }

    fn si(&mut self, op: u8, imm: u8, b1: u8, d1: u16) {
        let hw0 = ((op as u16) << 8) | (imm as u16);
        let hw1 = (((b1 & 15) as u16) << 12) | (d1 & 0x0FFF);
        self.cpu.write_u16(self.pc, hw0);
        self.cpu.write_u16(self.pc + 2, hw1);
        self.pc += 4;
    }

    fn ss1(&mut self, op: u8, len_m1: u8, b1: u8, d1: u16, b2: u8, d2: u16) {
        let hw0 = ((op as u16) << 8) | (len_m1 as u16);
        let hw1 = (((b1 & 15) as u16) << 12) | (d1 & 0x0FFF);
        let hw2 = (((b2 & 15) as u16) << 12) | (d2 & 0x0FFF);
        self.cpu.write_u16(self.pc, hw0);
        self.cpu.write_u16(self.pc + 2, hw1);
        self.cpu.write_u16(self.pc + 4, hw2);
        self.pc += 6;
    }

    fn ss2(&mut self, op: u8, l1_m1: u8, l2_m1: u8, b1: u8, d1: u16, b2: u8, d2: u16) {
        let hw0 = ((op as u16) << 8) | (((l1_m1 & 15) as u16) << 4) | ((l2_m1 & 15) as u16);
        let hw1 = (((b1 & 15) as u16) << 12) | (d1 & 0x0FFF);
        let hw2 = (((b2 & 15) as u16) << 12) | (d2 & 0x0FFF);
        self.cpu.write_u16(self.pc, hw0);
        self.cpu.write_u16(self.pc + 2, hw1);
        self.cpu.write_u16(self.pc + 4, hw2);
        self.pc += 6;
    }
}

pub const CODE_BASE: u32 = 0x1000;
pub const DATA_BASE: u32 = 0x4000;
pub const RECORD_AREA: u32 = 0x8000;
pub const RECORD_COUNT: usize = 64;
pub const RECORD_STRIDE: usize = 64;

pub fn load_mainframe_job(cpu: &mut CpuS360) {
    // Base registers:
    // R12 = CODE_BASE (0x1000)
    // R11 = DATA_BASE (0x4000)
    // R13 = Save Area (0x3000)
    cpu.gpr[12] = CODE_BASE;
    cpu.gpr[11] = DATA_BASE;
    cpu.gpr[13] = 0x3000;

    // 1. Initialize 256-byte TR translation table at DATA_BASE + 0x000 (EBCDIC/ASCII transform)
    for i in 0..256u32 {
        let mapped = ((i ^ 0x5A).wrapping_mul(3) & 0xFF) as u8;
        cpu.write_u8(DATA_BASE + i, mapped);
    }
    // Make 0..16 deterministic nibble mapping for fast relaxed-swizzle path
    for i in 0..16u32 {
        cpu.write_u8(DATA_BASE + i, ((i * 7 + 3) & 0xFF) as u8);
    }

    // 2. Initialize 256-byte TRT delimiter table at DATA_BASE + 0x100
    // Non-zero function byte at 0x2C (','), 0x3B (';'), 0x7C ('@')
    for i in 0..256u32 {
        cpu.write_u8(DATA_BASE + 0x100 + i, 0);
    }
    cpu.write_u8(DATA_BASE + 0x100 + 0x2C, 0x04);
    cpu.write_u8(DATA_BASE + 0x100 + 0x3B, 0x08);
    cpu.write_u8(DATA_BASE + 0x100 + 0x7C, 0x0C);

    // 3. Populate 64 mainframe records at RECORD_AREA (each 64 bytes):
    //    [0..32]: text payload (with delimiter at byte 20..29 for TRT)
    //    [32..40]: zoned decimal amount (8 bytes)
    //    [40..48]: zoned decimal tax/factor (8 bytes)
    //    [48..64]: packed scratchpad
    for r in 0..RECORD_COUNT {
        let rec_addr = RECORD_AREA + (r * RECORD_STRIDE) as u32;
        for b in 0..32usize {
            let v = if b == 20 + (r % 10) {
                if (r & 1) == 0 { 0x2C } else { 0x3B }
            } else {
                ((r + b) & 0x0F) as u8
            };
            cpu.write_u8(rec_addr + b as u32, v);
        }
        // Zoned decimal amount: e.g. "00012345" (with negative sign on every 5th record)
        let amt = 1000 + r * 37;
        let mut t = amt;
        for d in (0..8usize).rev() {
            let dig = (t % 10) as u8;
            t /= 10;
            let zone = if d == 7 && (r % 5 == 0) { 0xD0 } else { 0xF0 };
            cpu.write_u8(rec_addr + 32 + d as u32, zone | dig);
        }
        // Zoned factor: "00000013"
        for d in 0..6usize {
            cpu.write_u8(rec_addr + 40 + d as u32, 0xF0);
        }
        cpu.write_u8(rec_addr + 46, 0xF1);
        cpu.write_u8(rec_addr + 47, 0xF3);
    }

    // 4. Constants in DATA_BASE + 0x200..
    cpu.write_u32(DATA_BASE + 0x200, RECORD_AREA); // Base of records -> R4
    cpu.write_u32(DATA_BASE + 0x204, RECORD_STRIDE as u32); // Step -> R8
    cpu.write_u32(DATA_BASE + 0x208, RECORD_AREA + ((RECORD_COUNT - 1) * RECORD_STRIDE) as u32); // Limit -> R9
    cpu.write_u32(DATA_BASE + 0x20C, 0x0000_0000); // DASD seek offset
    // Packed decimal accumulator (8 bytes) at DATA_BASE + 0x220 = 0C
    cpu.write_u8(DATA_BASE + 0x227, 0x0C);
    // Packed constant 7 (2 bytes) at DATA_BASE + 0x230 = 00 7C
    cpu.write_u8(DATA_BASE + 0x230, 0x00);
    cpu.write_u8(DATA_BASE + 0x231, 0x7C);
    // HFP/FMA scratch at DATA_BASE + 0x240
    for i in 0..4u32 {
        cpu.write_u16(DATA_BASE + 0x240 + i * 2, (i as u16 + 3) * 2);
        cpu.write_u16(DATA_BASE + 0x250 + i * 2, (i as u16 + 5) * 3);
    }

    // 5. Channel Program (CCW Chain) at 0x2000, pointed to by CAW at 0x0048
    //    CCW 0 (0x2000): SEEK to 0x0000 (DATA_BASE + 0x20C, 4 bytes, CC)
    //    CCW 1 (0x2008): WRITE 256 bytes from RECORD_AREA (CD -> chains data!)
    //    CCW 2 (0x2010): WRITE 256 bytes from RECORD_AREA + 256 (CC)
    //    CCW 3 (0x2018): TIC to CCW 4 at 0x2020
    //    CCW 4 (0x2020): SEEK back to 0x0000 (4 bytes, CC)
    //    CCW 5 (0x2028): READ 512 bytes into 0xA000 (CC)
    //    CCW 6 (0x2030): SENSE 4 bytes into DATA_BASE + 0x260 (end)
    cpu.write_u32(0x0048, 0x0000_2000); // CAW
    // CCW 0: SEEK
    cpu.write_u32(0x2000, 0x0700_0000 | (DATA_BASE + 0x20C));
    cpu.write_u32(0x2004, 0x4000_0004); // CC
    // CCW 1: WRITE + CD
    cpu.write_u32(0x2008, 0x0100_0000 | RECORD_AREA);
    cpu.write_u32(0x200C, 0x8000_0100); // CD, 256 bytes
    // CCW 2: WRITE (chained data) + CC
    cpu.write_u32(0x2010, 0x0100_0000 | (RECORD_AREA + 256));
    cpu.write_u32(0x2014, 0x4000_0100); // CC, 256 bytes
    // CCW 3: TIC -> 0x2020
    cpu.write_u32(0x2018, 0x0800_2020);
    cpu.write_u32(0x201C, 0x0000_0000);
    // CCW 4: SEEK back to 0
    cpu.write_u32(0x2020, 0x0700_0000 | (DATA_BASE + 0x20C));
    cpu.write_u32(0x2024, 0x4000_0004); // CC
    // CCW 5: READ 512 bytes into 0xA000
    cpu.write_u32(0x2028, 0x0200_A000);
    cpu.write_u32(0x202C, 0x4000_0200); // CC, 512 bytes
    // CCW 6: SENSE
    cpu.write_u32(0x2030, 0x0400_0000 | (DATA_BASE + 0x260));
    cpu.write_u32(0x2034, 0x2000_0004); // SLI, end

    // 6. Assemble Mainframe S/360 Program at CODE_BASE (0x1000)
    let mut a = S360Asm::new(cpu, CODE_BASE);
    // Save caller regs STM R14,R12,12(R13)
    a.rs(0x90, 14, 12, 13, 12);
    // Load loop pointers: R4 = start, R8 = step, R9 = limit
    a.rx(0x58, 4, 0, 11, 0x200);
    a.rs(0x98, 8, 9, 11, 0x204);
    // R7 = 0 accumulator
    a.rr(0x17, 7, 7);

    let loop_pc = a.pc;
    // TRT 0(32,R4), 0x100(R11) -> finds delimiter in R1, func byte in R2
    a.ss1(0xDD, 31, 4, 0, 11, 0x100);
    // Add matched R1 + R2 into R7
    a.rr(0x1A, 7, 1);
    a.rr(0x1A, 7, 2);
    // TR 0(16,R4), 0(R11) -> translate first 16 bytes of record via Relaxed-SIMD LUT
    a.ss1(0xDC, 15, 4, 0, 11, 0);
    // MVC 48(16,R4), 0(R4) -> copy translated block into scratch [48..64]
    a.ss1(0xD2, 15, 4, 48, 4, 0);
    // XC 48(16,R4), 16(R4) -> XOR with bytes [16..32]
    a.ss1(0xD7, 15, 4, 48, 4, 16);

    // Packed decimal math:
    // PACK 48(6,R4), 32(8,R4)  (zoned amt -> packed 6B at 48)
    a.ss2(0xF2, 5, 7, 4, 48, 4, 32);
    // PACK 54(4,R4), 40(8,R4)  (zoned tax -> packed 4B at 54)
    a.ss2(0xF2, 3, 7, 4, 54, 4, 40);
    // ZAP 58(6,R4), 48(6,R4)
    a.ss2(0xF8, 5, 5, 4, 58, 4, 48);
    // MP 58(6,R4), 54(4,R4)    (amt * 13)
    a.ss2(0xFC, 5, 3, 4, 58, 4, 54);
    // DP 58(6,R4), 0x230(2,R11) (divide by 7 -> quotient 4B + rem 2B)
    a.ss2(0xFD, 5, 1, 4, 58, 11, 0x230);
    // AP 0x220(8,R11), 58(4,R4) (add quotient into grand ledger total)
    a.ss2(0xFA, 7, 3, 11, 0x220, 4, 58);
    // CP 58(4,R4), 0x230(2,R11)
    a.ss2(0xF9, 3, 1, 4, 58, 11, 0x230);
    // UNPK 32(8,R4), 58(4,R4)
    a.ss2(0xF3, 7, 3, 4, 32, 4, 58);

    // Call subroutine via BAL R14, sub_disp(R12) -> patched after loop
    let bal_pc = a.pc;
    a.rx(0x45, 14, 0, 12, 0);

    // BXLE R4, R8, loop_pc (R8=step, R9=limit)
    a.rs(0x87, 4, 8, 12, (loop_pc - CODE_BASE) as u16);

    // Channel I/O: TIO + SIO on device 0x00C0
    a.si(0x9D, 0, 0, 0x00C0);
    a.si(0x9C, 0, 0, 0x00C0);

    // CLC 0x260(64,R11) vs 0x260(R11)
    a.ss1(0xD5, 63, 11, 0x260, 11, 0x260); // CLC sense

    // HFP Relaxed-SIMD FMA pass: 0xB2 R9, 0x250(R11)
    a.rx(0x41, 9, 0, 11, 0x240);
    a.rs(0xB2, 9, 0, 11, 0x250);

    // SVC 7 and Halt
    a.rr(0x0A, 0, 7);
    a.rs(0x98, 14, 12, 13, 12); // LM restore
    a.rr(0x00, 0, 0);           // HALT

    // Subroutine at current PC:
    let sub_disp = (a.pc - CODE_BASE) as u16;
    // Patch BAL instruction
    let hw0 = ((0x45u16) << 8) | (14u16 << 4);
    let hw1 = (12u16 << 12) | (sub_disp & 0x0FFF);
    a.cpu.write_u16(bal_pc, hw0);
    a.cpu.write_u16(bal_pc + 2, hw1);

    // Subroutine body: SLL / SRL / MR / AR / BCR 15, R14
    a.rx(0x58, 3, 0, 4, 48); // L R3, 48(R4)
    a.rs(0x89, 3, 0, 0, 3);  // SLL R3, 3
    a.rs(0x88, 3, 0, 0, 1);  // SRL R3, 1
    a.rr(0x17, 7, 3);        // XR R7, R3
    a.rr(0x07, 15, 14);      // BR R14
}
