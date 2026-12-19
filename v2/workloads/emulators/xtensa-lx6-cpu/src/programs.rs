use crate::state::{XtensaLx6, DRAM_BASE, IRAM_BASE};

pub struct XAsm {
    pub base: u32,
    pub pc: u32,
    pub bytes: Vec<u8>,
    pub lits: Vec<(usize, u32)>, // (byte_off of L32R insn, u32 literal value)
}

impl XAsm {
    pub fn new(base: u32) -> Self {
        Self {
            base,
            pc: base,
            bytes: Vec::with_capacity(4096),
            lits: Vec::new(),
        }
    }

    #[inline]
    pub fn here(&self) -> u32 {
        self.pc
    }

    pub fn emit16(&mut self, insn: u16) {
        self.bytes.push((insn & 0xFF) as u8);
        self.bytes.push((insn >> 8) as u8);
        self.pc += 2;
    }

    pub fn emit24(&mut self, insn: u32) {
        self.bytes.push((insn & 0xFF) as u8);
        self.bytes.push(((insn >> 8) & 0xFF) as u8);
        self.bytes.push(((insn >> 16) & 0xFF) as u8);
        self.pc += 3;
    }

    fn patch24(&mut self, byte_off: usize, insn: u32) {
        self.bytes[byte_off] = (insn & 0xFF) as u8;
        self.bytes[byte_off + 1] = ((insn >> 8) & 0xFF) as u8;
        self.bytes[byte_off + 2] = ((insn >> 16) & 0xFF) as u8;
    }

    fn rrr(op0: u32, op1: u32, op2: u32, r: u32, s: u32, t: u32) -> u32 {
        (op0 & 0xF) | ((t & 0xF) << 4) | ((s & 0xF) << 8) | ((r & 0xF) << 12) | ((op1 & 0xF) << 16) | ((op2 & 0xF) << 20)
    }

    pub fn entry(&mut self, sp: u32, frame_bytes: u32) {
        let imm12 = (frame_bytes / 8) & 0xFFF;
        self.emit24(6 | (3 << 4) | ((sp & 0xF) << 8) | (imm12 << 12));
    }

    pub fn calln(&mut self, n: u32, target: u32) {
        let base = (self.pc & !3) + 4;
        let diff = ((target as i32) - (base as i32)) >> 2;
        let off18 = (diff as u32) & 0x3FFFF;
        self.emit24(5 | ((n & 3) << 4) | (off18 << 6));
    }

    pub fn l32r_const(&mut self, at: u32, val: u32) {
        let off = self.bytes.len();
        self.lits.push((off, val));
        self.emit24(1 | ((at & 0xF) << 4));
    }

    pub fn movi(&mut self, at: u32, imm12: i32) {
        let u = (imm12 as u32) & 0xFFF;
        let s = (u >> 8) & 0xF;
        let imm8 = u & 0xFF;
        self.emit24(2 | ((at & 0xF) << 4) | (s << 8) | (10 << 12) | (imm8 << 16));
    }

    pub fn l16si(&mut self, at: u32, as_r: u32, off_bytes: u32) {
        self.emit24(2 | ((at & 0xF) << 4) | ((as_r & 0xF) << 8) | (9 << 12) | (((off_bytes / 2) & 0xFF) << 16));
    }

    pub fn xor(&mut self, ar: u32, as_r: u32, at: u32) { self.emit24(Self::rrr(0, 1, 3, ar, as_r, at)); }
    pub fn mul16s(&mut self, ar: u32, as_r: u32, at: u32) { self.emit24(Self::rrr(0, 12, 13, ar, as_r, at)); }
    pub fn clamps(&mut self, ar: u32, as_r: u32, bits_minus7: u32) { self.emit24(Self::rrr(0, 3, 3, ar, as_r, bits_minus7)); }
    pub fn sext(&mut self, ar: u32, as_r: u32, bits_minus7: u32) { self.emit24(Self::rrr(0, 3, 2, ar, as_r, bits_minus7)); }
    pub fn nsau(&mut self, at: u32, as_r: u32) { self.emit24(Self::rrr(0, 0, 4, 15, as_r, at)); }
    pub fn ssai(&mut self, imm5: u32) { self.emit24(Self::rrr(0, 0, 4, 4, imm5 & 0xF, (imm5 >> 4) & 1)); }
    pub fn src(&mut self, ar: u32, as_r: u32, at: u32) { self.emit24(Self::rrr(0, 0, 8, ar, as_r, at)); }
    pub fn extui(&mut self, ar: u32, at: u32, shift: u32, mask_m1: u32) {
        self.emit24(Self::rrr(0, 4 | ((shift >> 4) & 1), mask_m1, ar, shift & 0xF, at));
    }

    pub fn loop_gtz(&mut self, s: u32) -> usize {
        let off = self.bytes.len();
        self.emit24(6 | (7 << 4) | ((s & 0xF) << 8) | (10 << 12));
        off
    }

    pub fn patch_loop_end(&mut self, loop_byte_off: usize) {
        let loop_pc = self.base + loop_byte_off as u32;
        let imm8 = (self.pc - (loop_pc + 4)) & 0xFF;
        let old = (self.bytes[loop_byte_off] as u32)
            | ((self.bytes[loop_byte_off + 1] as u32) << 8)
            | ((self.bytes[loop_byte_off + 2] as u32) << 16);
        self.patch24(loop_byte_off, (old & 0xFFFF) | (imm8 << 16));
    }

    pub fn bltui(&mut self, s: u32, b4u_idx: u32, target: u32) {
        let imm8 = ((target as i32) - ((self.pc + 4) as i32)) as u32 & 0xFF;
        self.emit24(6 | (11 << 4) | ((s & 0xF) << 8) | ((b4u_idx & 0xF) << 12) | (imm8 << 16));
    }

    pub fn l32i_n(&mut self, at: u32, as_r: u32, off_bytes: u32) {
        self.emit16((8 | ((at & 0xF) << 4) | ((as_r & 0xF) << 8) | (((off_bytes / 4) & 0xF) << 12)) as u16);
    }
    pub fn s32i_n(&mut self, at: u32, as_r: u32, off_bytes: u32) {
        self.emit16((9 | ((at & 0xF) << 4) | ((as_r & 0xF) << 8) | (((off_bytes / 4) & 0xF) << 12)) as u16);
    }
    pub fn add_n(&mut self, ar: u32, as_r: u32, at: u32) {
        self.emit16((10 | ((at & 0xF) << 4) | ((as_r & 0xF) << 8) | ((ar & 0xF) << 12)) as u16);
    }
    pub fn addi_n(&mut self, ar: u32, as_r: u32, imm: i32) {
        let t = if imm == -1 { 0u32 } else { (imm as u32) & 0xF };
        self.emit16((11 | (t << 4) | ((as_r & 0xF) << 8) | ((ar & 0xF) << 12)) as u16);
    }
    pub fn movi_n(&mut self, as_r: u32, imm7: i32) {
        let u = (imm7 as u32) & 0x7F;
        let t = (u >> 4) & 7;
        let r = u & 0xF;
        self.emit16((12 | (t << 4) | ((as_r & 0xF) << 8) | (r << 12)) as u16);
    }
    pub fn mov_n(&mut self, at: u32, as_r: u32) {
        self.emit16((13 | ((at & 0xF) << 4) | ((as_r & 0xF) << 8)) as u16);
    }
    pub fn retw_n(&mut self) { self.emit16(0xF01D); }
    pub fn nop_n(&mut self) { self.emit16(0xF03D); }
    pub fn halt_n(&mut self) { self.emit16(0xF06D); }
}

pub fn load_xtensa_workload(cpu: &mut XtensaLx6, seed: u32) {
    cpu.reset();

    let mut rng = seed;
    for i in 0..256u32 {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        let a = ((rng & 0x3FF) as i32 - 512) as i16;
        let b = (((rng >> 10) & 0x3FF) as i32 - 512) as i16;
        cpu.write16(DRAM_BASE + i * 2, a as u16);
        cpu.write16(DRAM_BASE + 0x1000 + i * 2, b as u16);
        cpu.write32(DRAM_BASE + 0x2000 + i * 4, rng);
    }

    // Reserve [IRAM_BASE .. IRAM_BASE + 0x100) for literal pool, emit code starting at IRAM_BASE + 0x100
    let code_base = IRAM_BASE + 0x100;
    let mut asm = XAsm::new(code_base);

    // Function 1: rec_fold(a2 = depth, a3 = acc) -> a2
    let fn_rec = asm.here();
    asm.entry(1, 32);
    let base_case_target = asm.here() + 3 + 2 + 2 + 3 + 3 + 2;
    asm.bltui(2, 2, base_case_target);
    asm.addi_n(10, 2, -1);
    asm.add_n(11, 3, 2);
    asm.calln(2, fn_rec);
    asm.xor(2, 10, 3);
    asm.retw_n();
    debug_assert_eq!(asm.here(), base_case_target);
    asm.add_n(2, 3, 2);
    asm.retw_n();

    while (asm.here() & 3) != 0 { asm.nop_n(); }
    // Function 2: dsp_kernel(a2 = ptrA, a3 = ptrB, a4 = count) -> a2
    let fn_dsp = asm.here();
    asm.entry(1, 48);
    asm.movi_n(5, 0);
    asm.movi_n(6, 0);
    let loop_dsp = asm.loop_gtz(4);
    asm.add_n(7, 6, 6);
    asm.add_n(8, 2, 7);
    asm.add_n(9, 3, 7);
    asm.l16si(10, 8, 0);
    asm.l16si(11, 9, 0);
    asm.mul16s(12, 10, 11);
    asm.clamps(12, 12, 9);
    asm.add_n(5, 5, 12);
    asm.addi_n(6, 6, 1);
    asm.nop_n();
    asm.patch_loop_end(loop_dsp);
    asm.mov_n(2, 5);
    asm.retw_n();

    while (asm.here() & 3) != 0 { asm.nop_n(); }
    // Function 3: bit_kernel(a2 = ptrIn, a3 = ptrOut, a4 = count) -> a2
    let fn_bit = asm.here();
    asm.entry(1, 32);
    asm.movi_n(5, 0);
    asm.ssai(13);
    let loop_bit = asm.loop_gtz(4);
    asm.l32i_n(6, 2, 0);
    asm.nsau(7, 6);
    asm.extui(8, 6, 7, 11);
    asm.sext(8, 8, 4);
    asm.src(9, 6, 8);
    asm.add_n(9, 9, 7);
    asm.s32i_n(9, 3, 0);
    asm.xor(5, 5, 9);
    asm.addi_n(2, 2, 4);
    asm.addi_n(3, 3, 4);
    asm.patch_loop_end(loop_bit);
    asm.mov_n(2, 5);
    asm.retw_n();

    while (asm.here() & 3) != 0 { asm.nop_n(); }
    let main_pc = asm.here();

    // Test 1: Deep CALL8 recursion (depth = 20 -> triggers 64-reg WindowOverflow/Underflow!)
    asm.movi_n(10, 20);
    asm.movi(11, 0x123);
    asm.calln(2, fn_rec);
    asm.l32r_const(4, DRAM_BASE + 0x3000);
    asm.s32i_n(10, 4, 0);

    // Test 2: Zero-overhead DSP loop via CALL4
    asm.l32r_const(6, DRAM_BASE);
    asm.l32r_const(7, DRAM_BASE + 0x1000);
    asm.movi(8, 256);
    asm.calln(1, fn_dsp);
    asm.s32i_n(6, 4, 4);

    // Test 3: Bitstream kernel via CALL8
    asm.l32r_const(10, DRAM_BASE + 0x2000);
    asm.l32r_const(11, DRAM_BASE + 0x3100);
    asm.movi(12, 256);
    asm.calln(2, fn_bit);
    asm.s32i_n(10, 4, 8);

    // Test 4: CALL12 -> recursive WindowOverflow12/Underflow12
    asm.movi_n(14, 14);
    asm.movi(15, 0x77);
    asm.calln(3, fn_rec);
    asm.s32i_n(14, 4, 12);

    asm.halt_n();

    // Patch L32R offsets relative to code_base (not IRAM_BASE!)
    for idx in 0..asm.lits.len() {
        let (insn_off, val) = asm.lits[idx];
        let lit_addr = IRAM_BASE + (idx as u32) * 4;
        cpu.write32(lit_addr, val);
        let insn_pc = code_base + insn_off as u32;
        let pc_base = (insn_pc + 3) & !3;
        let word_off = (((lit_addr as i32) - (pc_base as i32)) >> 2) as u32 & 0xFFFF;
        let t = asm.bytes[insn_off] & 0xF0;
        asm.patch24(insn_off, 1 | (t as u32) | (word_off << 8));
    }

    for (i, &b) in asm.bytes.iter().enumerate() {
        cpu.write8(code_base + i as u32, b);
    }
    cpu.pc = main_pc;
}
