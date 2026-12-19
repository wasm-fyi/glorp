use crate::memory::NdsBus;
use crate::regs::CpuKind;

pub const AL: u32 = 0xE;
pub const EQ: u32 = 0x0;
pub const NE: u32 = 0x1;
pub const LT: u32 = 0xB;
pub const GE: u32 = 0xA;

/// ARM32 instruction encoding helpers
pub struct ArmAsm {
    pub base: u32,
    pub code: Vec<u32>,
}

impl ArmAsm {
    pub fn new(base: u32) -> Self {
        Self {
            base,
            code: Vec::new(),
        }
    }

    pub fn pc(&self) -> u32 {
        self.base + (self.code.len() as u32) * 4
    }

    pub fn emit(&mut self, insn: u32) -> usize {
        let idx = self.code.len();
        self.code.push(insn);
        idx
    }

    /// Encode immediate operand (8-bit rotated right by even count) if possible
    pub fn encode_imm(val: u32) -> Option<u32> {
        for r in 0..16u32 {
            let v = val.rotate_left(r * 2);
            if v <= 0xFF {
                return Some((r << 8) | v);
            }
        }
        None
    }

    pub fn dp_imm(&mut self, cond: u32, op: u32, s: bool, rn: u32, rd: u32, imm: u32) {
        let enc = Self::encode_imm(imm).expect("imm not encodable");
        self.emit(
            (cond << 28)
                | (1 << 25)
                | (op << 21)
                | ((s as u32) << 20)
                | (rn << 16)
                | (rd << 12)
                | enc,
        );
    }

    pub fn dp_reg(
        &mut self,
        cond: u32,
        op: u32,
        s: bool,
        rn: u32,
        rd: u32,
        rm: u32,
        shift_type: u32,
        shift_amt: u32,
    ) {
        self.emit(
            (cond << 28)
                | (op << 21)
                | ((s as u32) << 20)
                | (rn << 16)
                | (rd << 12)
                | ((shift_amt & 0x1F) << 7)
                | ((shift_type & 3) << 5)
                | (rm & 0xF),
        );
    }

    /// Load arbitrary 32-bit constant into Rd using MOV + up to 3 ORRs
    pub fn mov32(&mut self, rd: u32, val: u32) {
        if let Some(_) = Self::encode_imm(val) {
            self.dp_imm(AL, 0xD, false, 0, rd, val);
            return;
        }
        let b0 = val & 0xFF;
        let b1 = val & 0xFF00;
        let b2 = val & 0xFF_0000;
        let b3 = val & 0xFF00_0000;
        self.dp_imm(AL, 0xD, false, 0, rd, b0);
        if b1 != 0 {
            self.dp_imm(AL, 0xC, false, rd, rd, b1);
        }
        if b2 != 0 {
            self.dp_imm(AL, 0xC, false, rd, rd, b2);
        }
        if b3 != 0 {
            self.dp_imm(AL, 0xC, false, rd, rd, b3);
        }
    }

    pub fn mov_reg(&mut self, rd: u32, rm: u32) {
        self.dp_reg(AL, 0xD, false, 0, rd, rm, 0, 0);
    }

    pub fn add_imm(&mut self, rd: u32, rn: u32, imm: u32) {
        self.dp_imm(AL, 0x4, false, rn, rd, imm);
    }

    pub fn sub_imm(&mut self, rd: u32, rn: u32, imm: u32) {
        self.dp_imm(AL, 0x2, false, rn, rd, imm);
    }

    pub fn subs_imm(&mut self, rd: u32, rn: u32, imm: u32) {
        self.dp_imm(AL, 0x2, true, rn, rd, imm);
    }

    pub fn add_reg(&mut self, rd: u32, rn: u32, rm: u32) {
        self.dp_reg(AL, 0x4, false, rn, rd, rm, 0, 0);
    }

    pub fn eor_reg(&mut self, rd: u32, rn: u32, rm: u32, shift_type: u32, amt: u32) {
        self.dp_reg(AL, 0x1, false, rn, rd, rm, shift_type, amt);
    }

    pub fn orr_imm(&mut self, rd: u32, rn: u32, imm: u32) {
        self.dp_imm(AL, 0xC, false, rn, rd, imm);
    }

    pub fn and_imm(&mut self, rd: u32, rn: u32, imm: u32) {
        self.dp_imm(AL, 0x0, false, rn, rd, imm);
    }

    pub fn tst_imm(&mut self, rn: u32, imm: u32) {
        self.dp_imm(AL, 0x8, true, rn, 0, imm);
    }

    pub fn cmp_imm(&mut self, rn: u32, imm: u32) {
        self.dp_imm(AL, 0xA, true, rn, 0, imm);
    }

    pub fn cmp_reg(&mut self, rn: u32, rm: u32) {
        self.dp_reg(AL, 0xA, true, rn, 0, rm, 0, 0);
    }

    pub fn mul(&mut self, rd: u32, rm: u32, rs: u32) {
        self.emit((AL << 28) | (rd << 16) | (rs << 8) | 0x90 | rm);
    }

    pub fn mla(&mut self, rd: u32, rm: u32, rs: u32, rn: u32) {
        self.emit((AL << 28) | (1 << 21) | (rd << 16) | (rn << 12) | (rs << 8) | 0x90 | rm);
    }

    pub fn umull(&mut self, rd_lo: u32, rd_hi: u32, rm: u32, rs: u32) {
        self.emit((AL << 28) | (0x8 << 20) | (rd_hi << 16) | (rd_lo << 12) | (rs << 8) | 0x90 | rm);
    }

    // ARMv5TE DSP ops
    pub fn smulbb(&mut self, rd: u32, rm: u32, rs: u32) {
        self.emit((AL << 28) | (0x16 << 20) | (rd << 16) | (rs << 8) | 0x80 | rm);
    }

    pub fn smlabb(&mut self, rd: u32, rm: u32, rs: u32, rn: u32) {
        self.emit((AL << 28) | (0x10 << 20) | (rd << 16) | (rn << 12) | (rs << 8) | 0x80 | rm);
    }

    pub fn clz(&mut self, rd: u32, rm: u32) {
        self.emit((AL << 28) | 0x016F_0F10 | (rd << 12) | rm);
    }

    pub fn qadd(&mut self, rd: u32, rm: u32, rn: u32) {
        self.emit((AL << 28) | 0x0100_0050 | (rn << 16) | (rd << 12) | rm);
    }

    pub fn ldr_imm(&mut self, rd: u32, rn: u32, off: i32) {
        let up = if off >= 0 { 1u32 } else { 0u32 };
        let mag = off.unsigned_abs() & 0xFFF;
        self.emit((AL << 28) | (1 << 26) | (1 << 24) | (up << 23) | (1 << 20) | (rn << 16) | (rd << 12) | mag);
    }

    pub fn str_imm(&mut self, rd: u32, rn: u32, off: i32) {
        let up = if off >= 0 { 1u32 } else { 0u32 };
        let mag = off.unsigned_abs() & 0xFFF;
        self.emit((AL << 28) | (1 << 26) | (1 << 24) | (up << 23) | (rn << 16) | (rd << 12) | mag);
    }

    pub fn ldr_post(&mut self, rd: u32, rn: u32, off: u32) {
        self.emit((AL << 28) | (1 << 26) | (1 << 23) | (1 << 20) | (rn << 16) | (rd << 12) | (off & 0xFFF));
    }

    pub fn str_post(&mut self, rd: u32, rn: u32, off: u32) {
        self.emit((AL << 28) | (1 << 26) | (1 << 23) | (rn << 16) | (rd << 12) | (off & 0xFFF));
    }

    pub fn strh_imm(&mut self, rd: u32, rn: u32, off: u32) {
        let hi = (off >> 4) & 0xF;
        let lo = off & 0xF;
        self.emit((AL << 28) | (1 << 24) | (1 << 23) | (1 << 22) | (rn << 16) | (rd << 12) | (hi << 8) | 0xB0 | lo);
    }

    pub fn ldrh_imm(&mut self, rd: u32, rn: u32, off: u32) {
        let hi = (off >> 4) & 0xF;
        let lo = off & 0xF;
        self.emit((AL << 28) | (1 << 24) | (1 << 23) | (1 << 22) | (1 << 20) | (rn << 16) | (rd << 12) | (hi << 8) | 0xB0 | lo);
    }

    pub fn push(&mut self, rlist: u32) {
        // STMDB sp!, {rlist}
        self.emit((AL << 28) | 0x092D_0000 | (rlist & 0xFFFF));
    }

    pub fn pop(&mut self, rlist: u32) {
        // LDMIA sp!, {rlist}
        self.emit((AL << 28) | 0x08BD_0000 | (rlist & 0xFFFF));
    }

    pub fn b_to(&mut self, cond: u32, target: u32) {
        let pc = self.pc();
        let diff = target.wrapping_sub(pc.wrapping_add(8)) as i32;
        let imm24 = ((diff >> 2) as u32) & 0x00FF_FFFF;
        self.emit((cond << 28) | (0xA << 24) | imm24);
    }

    pub fn bl_to(&mut self, target: u32) {
        let pc = self.pc();
        let diff = target.wrapping_sub(pc.wrapping_add(8)) as i32;
        let imm24 = ((diff >> 2) as u32) & 0x00FF_FFFF;
        self.emit((AL << 28) | (0xB << 24) | imm24);
    }

    pub fn b_placeholder(&mut self, cond: u32) -> usize {
        self.emit((cond << 28) | (0xA << 24))
    }

    pub fn patch_b(&mut self, idx: usize, target: u32) {
        let pc = self.base + (idx as u32) * 4;
        let diff = target.wrapping_sub(pc.wrapping_add(8)) as i32;
        let imm24 = ((diff >> 2) as u32) & 0x00FF_FFFF;
        self.code[idx] = (self.code[idx] & 0xFF00_0000) | imm24;
    }

    pub fn bx(&mut self, rm: u32) {
        self.emit((AL << 28) | 0x012F_FF10 | rm);
    }

    pub fn blx_reg(&mut self, rm: u32) {
        self.emit((AL << 28) | 0x012F_FF30 | rm);
    }

    pub fn mrc_cp15(&mut self, rd: u32, cn: u32, cm: u32, op2: u32) {
        self.emit(
            (AL << 28)
                | 0x0E10_0F10
                | ((cn & 0xF) << 16)
                | ((rd & 0xF) << 12)
                | ((op2 & 7) << 5)
                | (cm & 0xF),
        );
    }

    pub fn swi(&mut self, comment: u32) {
        self.emit((AL << 28) | (0xF << 24) | ((comment & 0xFF) << 16));
    }

    pub fn write_to(&self, bus: &mut NdsBus, cpu: CpuKind, dest: u32) {
        for (i, &w) in self.code.iter().enumerate() {
            bus.write32(cpu, dest + (i as u32) * 4, w);
        }
    }
}

/// 16-bit Thumb assembler
pub struct ThumbAsm {
    pub code: Vec<u16>,
}

impl ThumbAsm {
    pub fn new() -> Self {
        Self { code: Vec::new() }
    }

    pub fn offset(&self) -> usize {
        self.code.len()
    }

    pub fn emit(&mut self, insn: u16) -> usize {
        let i = self.code.len();
        self.code.push(insn);
        i
    }

    pub fn push(&mut self, rlist: u8, lr: bool) {
        self.emit(0xB400 | ((lr as u16) << 8) | (rlist as u16));
    }

    pub fn pop(&mut self, rlist: u8, pc: bool) {
        self.emit(0xBC00 | ((pc as u16) << 8) | (rlist as u16));
    }

    pub fn mov_imm(&mut self, rd: u16, imm8: u8) {
        self.emit(0x2000 | ((rd & 7) << 8) | (imm8 as u16));
    }

    pub fn add_imm8(&mut self, rd: u16, imm8: u8) {
        self.emit(0x3000 | ((rd & 7) << 8) | (imm8 as u16));
    }

    pub fn sub_imm8(&mut self, rd: u16, imm8: u8) {
        self.emit(0x3800 | ((rd & 7) << 8) | (imm8 as u16));
    }

    pub fn cmp_imm8(&mut self, rd: u16, imm8: u8) {
        self.emit(0x2800 | ((rd & 7) << 8) | (imm8 as u16));
    }

    pub fn lsl_imm(&mut self, rd: u16, rs: u16, imm5: u16) {
        self.emit(((imm5 & 0x1F) << 6) | ((rs & 7) << 3) | (rd & 7));
    }

    pub fn lsr_imm(&mut self, rd: u16, rs: u16, imm5: u16) {
        self.emit(0x0800 | ((imm5 & 0x1F) << 6) | ((rs & 7) << 3) | (rd & 7));
    }

    pub fn add_reg3(&mut self, rd: u16, rs: u16, rn: u16) {
        self.emit(0x1800 | ((rn & 7) << 6) | ((rs & 7) << 3) | (rd & 7));
    }

    pub fn eor_reg(&mut self, rd: u16, rs: u16) {
        self.emit(0x4040 | ((rs & 7) << 3) | (rd & 7));
    }

    pub fn mul_reg(&mut self, rd: u16, rs: u16) {
        self.emit(0x4340 | ((rs & 7) << 3) | (rd & 7));
    }

    pub fn ldr_imm(&mut self, rd: u16, rb: u16, word_off: u16) {
        self.emit(0x6800 | ((word_off & 0x1F) << 6) | ((rb & 7) << 3) | (rd & 7));
    }

    pub fn str_imm(&mut self, rd: u16, rb: u16, word_off: u16) {
        self.emit(0x6000 | ((word_off & 0x1F) << 6) | ((rb & 7) << 3) | (rd & 7));
    }

    pub fn ldmia(&mut self, rb: u16, rlist: u8) {
        self.emit(0xC800 | ((rb & 7) << 8) | (rlist as u16));
    }

    pub fn stmia(&mut self, rb: u16, rlist: u8) {
        self.emit(0xC000 | ((rb & 7) << 8) | (rlist as u16));
    }

    pub fn bcond(&mut self, cond: u16, target_idx: usize) {
        let cur = self.code.len() as i32;
        let off = (target_idx as i32) - (cur + 2);
        self.emit(0xD000 | ((cond & 0xF) << 8) | ((off as u8) as u16));
    }

    pub fn bx(&mut self, reg: u16) {
        self.emit(0x4700 | ((reg & 0xF) << 3));
    }

    pub fn write_to(&self, bus: &mut NdsBus, cpu: CpuKind, dest: u32) {
        for (i, &h) in self.code.iter().enumerate() {
            bus.write16(cpu, dest + (i as u32) * 2, h);
        }
    }
}

pub const NUM_IPC_BATCHES: u32 = 48;

/// Assemble and load both ARM946E-S and ARM7TDMI NDS firmware programs
pub fn load_nds_firmware(bus: &mut NdsBus) {
    // Initialize Palette RAM with deterministic 16-color palettes
    for i in 0..bus.pal_ram.len() {
        bus.pal_ram[i] = ((i.wrapping_mul(37) ^ (i >> 2) ^ 0x5A) & 0xFF) as u8;
    }

    build_arm9_vectors_and_irq(bus);
    build_arm9_itcm_kernel(bus);
    build_arm9_thumb_filter(bus);
    build_arm9_main(bus);

    build_arm7_vectors_and_irq(bus);
    build_arm7_thumb_audio_worker(bus);
    build_arm7_main(bus);
}

fn build_arm9_vectors_and_irq(bus: &mut NdsBus) {
    // Vector at ITCM 0x0000_0018: B 0x0000_0040
    let mut vec = ArmAsm::new(0x0000_0018);
    vec.b_to(AL, 0x0000_0040);
    vec.write_to(bus, CpuKind::Arm9, 0x0000_0018);

    // ARM9 IRQ handler at ITCM 0x0000_0040
    let mut irq = ArmAsm::new(0x0000_0040);
    irq.push(0x500F); // r0-r3, r12, lr
    irq.mov32(0, 0x0400_0214); // IF
    irq.ldr_imm(1, 0, 0);
    irq.str_imm(1, 0, 0); // acknowledge all pending bits
    irq.mov32(2, 0x027C_0000); // DTCM IRQ counter
    irq.ldr_imm(3, 2, 0);
    irq.add_imm(3, 3, 1);
    irq.str_imm(3, 2, 0);
    irq.pop(0x500F);
    // SUBS pc, lr, #4 (restores CPSR from SPSR_irq)
    irq.dp_imm(AL, 0x2, true, 14, 15, 4);
    irq.write_to(bus, CpuKind::Arm9, 0x0000_0040);
}

/// Assembles ARM9 ITCM DSP kernel (staged at Main RAM 0x0200_1000, executed at ITCM 0x0000_0100).
/// Input: r0 = batch_id, r1 = dtcm_buf (0x027C_0100)
/// Output: r0 = DSP checksum
fn build_arm9_itcm_kernel(bus: &mut NdsBus) {
    let mut a = ArmAsm::new(0x0000_0100);
    a.push(0x4FF0); // r4-r11, lr

    a.mov_reg(4, 0); // r4 = batch_id
    a.mov_reg(5, 1); // r5 = buf ptr
    a.mov32(6, 0x1357_9BDF); // r6 = running DSP state
    a.add_reg(6, 6, 4);
    a.mov32(7, 32); // r7 = loop count (32 words)
    a.mov32(8, 0x0400_0280); // r8 = hardware div/sqrt IO base

    // Set DIVCNT = 0 (32/32) and SQRTCNT = 0 (32-bit)
    a.dp_imm(AL, 0xD, false, 0, 9, 0);
    a.strh_imm(9, 8, 0x00); // DIVCNT
    a.strh_imm(9, 8, 0x30); // SQRTCNT (0x2B0 - 0x280 = 0x30)

    let loop_pc = a.pc();
    // Mix batch & state using ARMv5TE SMULBB, SMLABB, CLZ, QADD, UMULL
    a.mov32(9, 0x019D_0073);
    a.smulbb(10, 6, 9);          // signed 16x16 multiply
    a.smlabb(10, 4, 9, 10);      // signed 16x16 MAC
    a.clz(11, 10);               // leading zeros
    a.add_reg(10, 10, 11);
    a.qadd(6, 6, 10);            // saturating 32-bit add
    a.eor_reg(6, 6, 10, 3, 7);   // EOR with ROR #7
    a.umull(2, 3, 6, 9);         // 32x32->64 unsigned multiply
    a.eor_reg(6, 2, 3, 0, 0);

    // Every 8th word, invoke NDS hardware divider & sqrt engine
    a.tst_imm(7, 7);
    let skip_hw = a.b_placeholder(NE);
    a.str_imm(6, 8, 0x10);       // DIV_NUMER_L (0x290)
    a.add_imm(11, 7, 13);        // non-zero denom
    a.str_imm(11, 8, 0x18);      // DIV_DENOM_L (0x298)
    a.ldr_imm(2, 8, 0x20);       // DIV_RESULT_L (0x2A0)
    a.ldr_imm(3, 8, 0x28);       // DIVREM_RESULT_L (0x2A8)
    a.str_imm(6, 8, 0x38);       // SQRT_PARAM_L (0x2B8)
    a.ldr_imm(11, 8, 0x34);      // SQRT_RESULT (0x2B4)
    a.add_reg(6, 6, 2);
    a.eor_reg(6, 6, 3, 0, 5);
    a.add_reg(6, 6, 11);
    let after_hw = a.pc();
    a.patch_b(skip_hw, after_hw);

    // Store generated word into DTCM scratchpad
    a.str_post(6, 5, 4);
    a.subs_imm(7, 7, 1);
    a.b_to(NE, loop_pc);

    a.mov_reg(0, 6);
    a.pop(0x4FF0);
    a.bx(14);

    // Stage in Main RAM at 0x0200_1000 so ARM9 DMA0 copies it into ITCM 0x0000_0100!
    a.write_to(bus, CpuKind::Arm9, 0x0200_1000);
}

/// Assembles ARM9 Thumb-mode filter (staged at Main RAM 0x0200_1400, executed at ITCM 0x0000_0300).
/// Input: r0 = ptr (DTCM buf), r1 = word_count (32), r2 = seed
/// Output: r0 = filtered digest
fn build_arm9_thumb_filter(bus: &mut NdsBus) {
    let mut t = ThumbAsm::new();
    t.push(0x70, true); // push {r4, r5, r6, lr}
    t.mov_imm(3, 0x6D); // r3 = multiplier constant (0x6D)
    t.lsl_imm(4, 3, 8);
    t.add_reg3(3, 3, 4); // r3 = 0x6D6D

    let loop_idx = t.offset();
    t.ldr_imm(4, 0, 0);     // r4 = *r0
    t.eor_reg(2, 4);        // seed ^= word
    t.mul_reg(2, 3);        // seed *= 0x6D6D
    t.lsr_imm(5, 2, 13);    // r5 = seed >> 13
    t.eor_reg(2, 5);        // seed ^= (seed >> 13)
    t.add_reg3(4, 4, 2);    // word += seed
    t.str_imm(4, 0, 0);     // *r0 = word (in-place filter)
    t.add_imm8(0, 4);       // ptr += 4
    t.sub_imm8(1, 1);       // count -= 1
    t.bcond(1, loop_idx);   // BNE loop

    t.mov_imm(0, 0);
    t.add_reg3(0, 0, 2);    // r0 = seed
    t.pop(0x70, false);     // pop {r4, r5, r6}
    t.pop(0x04, false);     // pop {r2} (original lr)
    t.bx(2);                // BX r2 -> returns to ARM mode!

    // Stage in Main RAM at 0x0200_1400 for DMA0 copy into ITCM 0x0000_0300
    t.write_to(bus, CpuKind::Arm9, 0x0200_1400);
}

fn build_arm9_main(bus: &mut NdsBus) {
    let mut a = ArmAsm::new(0x0200_0000);

    // 1. Read CP15 Main ID & Cache Type into DTCM accumulator
    a.mrc_cp15(0, 0, 0, 0);
    a.mrc_cp15(1, 0, 0, 1);
    a.eor_reg(0, 0, 1, 0, 0);
    a.mov32(2, 0x027C_0010);
    a.str_imm(0, 2, 0);

    // 2. DMA0 copy ITCM ARM kernel (0x0200_1000 -> 0x0000_0100, 128 words)
    a.mov32(10, 0x0400_0000); // IO base
    a.mov32(0, 0x0200_1000);
    a.str_imm(0, 10, 0x0B0);  // DMA0SAD
    a.mov32(0, 0x0000_0100);
    a.str_imm(0, 10, 0x0B4);  // DMA0DAD
    a.mov32(0, 0x8400_0080);  // Enable | 32-bit | 128 words
    a.str_imm(0, 10, 0x0B8);  // DMA0CNT

    // DMA0 copy ITCM Thumb filter (0x0200_1400 -> 0x0000_0300, 32 words)
    a.mov32(0, 0x0200_1400);
    a.str_imm(0, 10, 0x0B0);
    a.mov32(0, 0x0000_0300);
    a.str_imm(0, 10, 0x0B4);
    a.mov32(0, 0x8400_0020);
    a.str_imm(0, 10, 0x0B8);

    // 3. Configure IPC FIFO, IPCSYNC, Timers, and Interrupts
    a.mov32(0, 0x8408);       // ENABLE | RECV_NONEMPTY_IRQ | SEND_CLEAR
    a.str_imm(0, 10, 0x184);  // IPCFIFOCNT
    a.mov32(0, 0x4100);       // IRQ_EN | out=1
    a.str_imm(0, 10, 0x180);  // IPCSYNC
    a.mov32(0, 0x0007_0008);  // IE: TIMER0 | IPC_SYNC | IPC_SEND_EMPTY | IPC_RECV_NEMPTY
    a.str_imm(0, 10, 0x210);  // IE
    a.mov32(0, 1);
    a.str_imm(0, 10, 0x208);  // IME = 1
    // Start Timer0 (reload = 0xFC00, prescale = /1, IRQ enable)
    a.mov32(0, 0x00C0_FC00);
    a.str_imm(0, 10, 0x100);

    // 4. Main batch loop: r4 = batch (0..NUM_IPC_BATCHES), r5 = result log ptr
    a.mov32(4, 0);
    a.mov32(5, 0x0202_0000);

    let batch_loop = a.pc();
    // Call ITCM ARM9 DSP kernel (0x0000_0100)
    a.mov_reg(0, 4);
    a.mov32(1, 0x027C_0100);
    a.mov32(12, 0x0000_0100);
    a.blx_reg(12);
    a.mov_reg(6, 0); // r6 = DSP digest

    // Call ITCM Thumb filter (0x0000_0301 -> switches to Thumb & back!)
    a.mov32(0, 0x027C_0100);
    a.mov32(1, 32);
    a.mov_reg(2, 6);
    a.mov32(12, 0x0000_0301);
    a.blx_reg(12);
    a.mov_reg(6, 0); // r6 = Thumb-filtered digest

    // DMA1: DTCM buf (0x027C_0100) -> Shared Main RAM packet buf (0x0201_0000), 32 words
    a.mov32(0, 0x027C_0100);
    a.str_imm(0, 10, 0x0BC);  // DMA1SAD
    a.mov32(0, 0x0201_0000);
    a.str_imm(0, 10, 0x0C0);  // DMA1DAD
    a.mov32(0, 0x8400_0020);  // Enable | 32-bit | 32 words
    a.str_imm(0, 10, 0x0C4);  // DMA1CNT

    // DMA2: DTCM buf -> VRAM tile slot (0x0600_0000 + (batch & 31) * 128), 32 words
    a.mov32(0, 0x027C_0100);
    a.str_imm(0, 10, 0x0C8);  // DMA2SAD
    a.and_imm(1, 4, 31);
    a.dp_reg(AL, 0xD, false, 0, 1, 1, 0, 7); // * 128
    a.mov32(2, 0x0600_0000);
    a.add_reg(1, 1, 2);
    a.str_imm(1, 10, 0x0CC);  // DMA2DAD
    a.mov32(0, 0x8400_0020);
    a.str_imm(0, 10, 0x0D0);  // DMA2CNT

    // Wait until IPC send FIFO is not full (bit 1 == 0)
    let wait_send = a.pc();
    a.ldr_imm(0, 10, 0x184);
    a.tst_imm(0, 0x02);
    a.b_to(NE, wait_send);

    // Push 4-word job packet to ARM7 via IPCFIFOSEND (0x0400_0188)
    a.str_imm(4, 10, 0x188);  // word 0: batch_id
    a.mov32(0, 0x0201_0000);
    a.str_imm(0, 10, 0x188);  // word 1: shared buf addr
    a.mov32(0, 32);
    a.str_imm(0, 10, 0x188);  // word 2: word count
    a.str_imm(6, 10, 0x188);  // word 3: digest

    // Pulse IPCSYNC IRQ to ARM7 with batch nibble
    a.and_imm(0, 4, 0xF);
    a.dp_reg(AL, 0xD, false, 0, 0, 0, 0, 8);
    a.orr_imm(0, 0, 0x6000);  // IRQ_EN (bit14) | SEND_IRQ (bit13)
    a.str_imm(0, 10, 0x180);

    // Wait for 4-word reply from ARM7 via IPCFIFORECV (0x0410_0000)
    a.mov32(11, 0x0410_0000);
    for dst_reg in [7u32, 8, 9, 3] {
        let wait_r = a.pc();
        a.ldr_imm(0, 10, 0x184);
        a.tst_imm(0, 0x0100); // RECV_EMPTY
        a.b_to(NE, wait_r);
        a.ldr_imm(dst_reg, 11, 0);
    }

    // Fold reply into DTCM accumulator & result log
    a.mov32(2, 0x027C_0010);
    a.ldr_imm(0, 2, 0);
    a.eor_reg(0, 0, 7, 0, 0);
    a.add_reg(0, 0, 8);
    a.eor_reg(0, 0, 9, 3, 11);
    a.add_reg(0, 0, 3);
    a.str_imm(0, 2, 0);
    a.str_post(0, 5, 4);

    a.add_imm(4, 4, 1);
    a.cmp_imm(4, NUM_IPC_BATCHES);
    a.b_to(LT, batch_loop);

    // Send termination sentinel to ARM7 (4 words)
    a.mov32(0, 0xDEAD_0000);
    a.str_imm(0, 10, 0x188);
    a.str_imm(0, 10, 0x188);
    a.str_imm(0, 10, 0x188);
    a.str_imm(0, 10, 0x188);

    // Wait for final ack word from ARM7
    let wait_done = a.pc();
    a.ldr_imm(0, 10, 0x184);
    a.tst_imm(0, 0x0100);
    a.b_to(NE, wait_done);
    a.ldr_imm(0, 11, 0);
    a.mov32(2, 0x027C_0014);
    a.str_imm(0, 2, 0);

    a.swi(0xFF); // Done!
    a.write_to(bus, CpuKind::Arm9, 0x0200_0000);
}

fn build_arm7_vectors_and_irq(bus: &mut NdsBus) {
    let mut vec = ArmAsm::new(0x0380_0018);
    vec.b_to(AL, 0x0380_0040);
    vec.write_to(bus, CpuKind::Arm7, 0x0380_0018);

    let mut irq = ArmAsm::new(0x0380_0040);
    irq.push(0x500F);
    irq.mov32(0, 0x0400_0214);
    irq.ldr_imm(1, 0, 0);
    irq.str_imm(1, 0, 0);
    irq.mov32(2, 0x0380_4000);
    irq.ldr_imm(3, 2, 0);
    irq.add_imm(3, 3, 1);
    irq.str_imm(3, 2, 0);
    irq.pop(0x500F);
    irq.dp_imm(AL, 0x2, true, 14, 15, 4);
    irq.write_to(bus, CpuKind::Arm7, 0x0380_0040);
}

/// ARM7 Thumb-mode ADPCM audio & checksum worker at 0x0380_0400
/// Input: r0 = shared_buf_addr, r1 = count, r2 = arm9_digest, r3 = shared_wram_dst
/// Output: r0 = audio_hash, r1 = mixed_peak
fn build_arm7_thumb_audio_worker(bus: &mut NdsBus) {
    let mut t = ThumbAsm::new();
    t.push(0xF0, true); // push {r4, r5, r6, r7, lr}
    t.mov_imm(4, 0x3B); // r4 = mixer multiplier
    t.lsl_imm(5, 4, 8);
    t.add_reg3(4, 4, 5); // r4 = 0x3B3B
    t.mov_imm(5, 0);     // r5 = peak accumulator

    let loop_idx = t.offset();
    t.ldr_imm(6, 0, 0);  // r6 = *buf
    t.add_reg3(6, 6, 2); // mix with digest
    t.lsr_imm(7, 6, 9);
    t.eor_reg(6, 7);
    t.mul_reg(2, 4);
    t.eor_reg(2, 6);
    t.add_reg3(5, 5, 6);
    // Write mixed audio word into Shared WRAM
    t.str_imm(6, 3, 0);
    t.add_imm8(0, 4);
    t.add_imm8(3, 4);
    t.sub_imm8(1, 1);
    t.bcond(1, loop_idx); // BNE

    t.mov_imm(0, 0);
    t.add_reg3(0, 0, 2); // r0 = audio_hash
    t.mov_imm(1, 0);
    t.add_reg3(1, 1, 5); // r1 = mixed_peak
    t.pop(0xF0, false);  // pop {r4-r7}
    t.pop(0x04, false);  // pop {r2} (saved ARM lr)
    t.bx(2);             // return to ARM7 ARM mode

    t.write_to(bus, CpuKind::Arm7, 0x0380_0400);
}

fn build_arm7_main(bus: &mut NdsBus) {
    let mut a = ArmAsm::new(0x0380_0100);

    a.mov32(10, 0x0400_0000);
    a.mov32(11, 0x0410_0000);

    // Enable IPC FIFO, IPCSYNC IRQ, Timer0, IME
    a.mov32(0, 0x8408);
    a.str_imm(0, 10, 0x184);
    a.mov32(0, 0x4200);
    a.str_imm(0, 10, 0x180);
    a.mov32(0, 0x0007_0008);
    a.str_imm(0, 10, 0x210);
    a.mov32(0, 1);
    a.str_imm(0, 10, 0x208);
    a.mov32(0, 0x00C0_FD00);
    a.str_imm(0, 10, 0x100);

    let srv_loop = a.pc();
    // Receive 4 words from ARM9 -> r4 (cmd), r5 (addr), r6 (count), r7 (digest)
    for dst_reg in [4u32, 5, 6, 7] {
        let wait_r = a.pc();
        a.ldr_imm(0, 10, 0x184);
        a.tst_imm(0, 0x0100);
        a.b_to(NE, wait_r);
        a.ldr_imm(dst_reg, 11, 0);
    }

    // Check termination sentinel 0xDEAD_0000
    a.mov32(0, 0xDEAD_0000);
    a.cmp_reg(4, 0);
    let done_branch = a.b_placeholder(EQ);

    // Call ARM7 Thumb audio worker (0x0380_0401) using ARMv4T-compatible BX trampoline!
    a.mov_reg(0, 5);
    a.mov_reg(1, 6);
    a.mov_reg(2, 7);
    // Shared WRAM write offset: 0x0300_0000 + (cmd & 31) * 128
    a.and_imm(3, 4, 31);
    a.dp_reg(AL, 0xD, false, 0, 3, 3, 0, 7);
    a.mov32(8, 0x0300_0000);
    a.add_reg(3, 3, 8);
    a.mov32(12, 0x0380_0401);
    // MOV lr, pc (sets lr to pc+8, which is the instruction right after BX r12!)
    a.mov_reg(14, 15);
    a.bx(12);
    // Returns here with r0 = audio_hash, r1 = mixed_peak
    a.mov_reg(8, 0);
    a.mov_reg(9, 1);

    // Write sound channel register at 0x0400_0400 + (cmd & 15) * 4
    a.and_imm(0, 4, 15);
    a.dp_reg(AL, 0xD, false, 0, 0, 0, 0, 2);
    a.mov32(1, 0x0400_0400);
    a.add_reg(1, 1, 0);
    a.str_imm(8, 1, 0);

    // Read ARM7 IRQ counter
    a.mov32(0, 0x0380_4000);
    a.ldr_imm(2, 0, 0);

    // Push 4-word reply back to ARM9 via IPCFIFOSEND
    a.str_imm(4, 10, 0x188);
    a.str_imm(8, 10, 0x188);
    a.str_imm(9, 10, 0x188);
    a.str_imm(2, 10, 0x188);

    // Pulse IPCSYNC back to ARM9
    a.and_imm(0, 4, 0xF);
    a.dp_reg(AL, 0xD, false, 0, 0, 0, 0, 8);
    a.orr_imm(0, 0, 0x6000);
    a.str_imm(0, 10, 0x180);

    a.b_to(AL, srv_loop);

    let done_pc = a.pc();
    a.patch_b(done_branch, done_pc);
    a.mov32(0, 0xCAFE_BABE);
    a.str_imm(0, 10, 0x188);
    a.swi(0xFF);

    a.write_to(bus, CpuKind::Arm7, 0x0380_0100);
}
