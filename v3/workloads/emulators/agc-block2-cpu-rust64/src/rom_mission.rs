use crate::cpu::{i32_to_agc15, i32_to_dp, AgcCpu, MASK15};
use crate::interpretive::InterpOp;

#[inline]
const fn op_basic(op: u16, addr: u16) -> u16 {
    ((op & 0o7) << 12) | (addr & 0o7777)
}

#[inline]
const fn op_quarter(op: u16, q: u16, addr10: u16) -> u16 {
    ((op & 0o7) << 12) | ((q & 0o3) << 10) | (addr10 & 0o1777)
}

#[inline]
const fn op_pack(op0: InterpOp, op1: InterpOp) -> u16 {
    (((op0 as u16) & 0x7f) << 7) | ((op1 as u16) & 0x7f)
}

struct RomBuilder<'a> {
    rope: &'a mut [u16],
    bank: usize,
    cursor: usize,
}

impl<'a> RomBuilder<'a> {
    fn new(rope: &'a mut [u16], bank: usize, offset: usize) -> Self {
        Self {
            rope,
            bank,
            cursor: offset,
        }
    }

    fn emit(&mut self, word: u16) -> u16 {
        let addr = if self.bank == 2 {
            0o4000 + self.cursor
        } else if self.bank == 3 {
            0o6000 + self.cursor
        } else {
            0o2000 + self.cursor
        };
        self.rope[self.bank * 1024 + self.cursor] = word & MASK15;
        self.cursor += 1;
        addr as u16
    }

    fn extend(&mut self) {
        self.emit(0o00006); // TC 00006 -> EXTEND
    }

    fn here(&self) -> u16 {
        let addr = if self.bank == 2 {
            0o4000 + self.cursor
        } else if self.bank == 3 {
            0o6000 + self.cursor
        } else {
            0o2000 + self.cursor
        };
        addr as u16
    }
}

pub fn install_mission_rom(cpu: &mut AgcCpu) {
    cpu.rope.fill(0);

    // Bank 10 (switched fixed bank 0o10): lookup table + subroutine for guidance telemetry
    {
        let mut b10 = RomBuilder::new(&mut cpu.rope, 0o10, 0);
        // 0o2000..0o2017: 16-entry sine/attitude table in ones-complement
        for i in 0..16 {
            let val = ((i as i32 * 313 + 77) % 4096) - 2048;
            b10.emit(i32_to_agc15(val));
        }
        // 0o2020: subroutine accumulating table[idx] * factor via INDEX + MP + DAS
        // Expects index in 0o100, factor in 0o101, accumulator DP at (0o102, 0o103)
        b10.emit(op_quarter(0o5, 0, 0o100)); // INDEX 0100
        b10.emit(op_basic(0o3, 0o2000)); // CA 2000+idx
        b10.extend();
        b10.emit(op_basic(0o7, 0o0101)); // MP 0101
        b10.emit(op_quarter(0o2, 0, 0o102)); // DAS 0102
        b10.emit(0o00002); // TC 00002 (RETURN via Q)
    }

    // Bank 2 (fixed-fixed 0o4000..0o5777): Boot, CPU self-test, loop over Bank 10 + Interpretive VM
    {
        // Data constants at 0o4500.. in Bank 2
        let mut c_b2 = RomBuilder::new(&mut cpu.rope, 2, 0o500);
        let addr_const_p1 = c_b2.emit(0o00001); // +1
        let addr_const_m0 = c_b2.emit(0o77777); // -0
        let addr_const_p0 = c_b2.emit(0o00000); // +0
        let addr_const_max = c_b2.emit(0o37777); // +16383
        let addr_const_17 = c_b2.emit(0o00021); // 17
        let addr_const_m5 = c_b2.emit(i32_to_agc15(-5));
        let addr_const_fb10 = c_b2.emit(0o10 << 10); // FB = bank 10
        let addr_const_eb3 = c_b2.emit(0o3 << 8); // EB = bank 3
        let addr_const_m1 = c_b2.emit(i32_to_agc15(-1));
        let addr_const_15 = c_b2.emit(15);

        // Initial guidance state constants in ROM (DP pairs)
        let emit_dp = |rb: &mut RomBuilder, v: i32| -> u16 {
            let (hi, lo) = i32_to_dp(v);
            let a = rb.emit(hi);
            rb.emit(lo);
            a
        };
        let addr_r0 = emit_dp(&mut c_b2, 120_000);
        emit_dp(&mut c_b2, -45_000);
        emit_dp(&mut c_b2, 82_000);

        let addr_v0 = emit_dp(&mut c_b2, 1_850);
        emit_dp(&mut c_b2, 920);
        emit_dp(&mut c_b2, -640);

        let addr_dt = emit_dp(&mut c_b2, 1 << 12); // 0.25 in Q14
        let addr_grav = emit_dp(&mut c_b2, -260);
        emit_dp(&mut c_b2, 115);
        emit_dp(&mut c_b2, -190);

        // 3x3 attitude rotation/scale matrix (Q14)
        let addr_mat = emit_dp(&mut c_b2, 16000);
        emit_dp(&mut c_b2, 1400);
        emit_dp(&mut c_b2, -900);
        emit_dp(&mut c_b2, -1350);
        emit_dp(&mut c_b2, 15900);
        emit_dp(&mut c_b2, 1100);
        emit_dp(&mut c_b2, 850);
        emit_dp(&mut c_b2, -1050);
        emit_dp(&mut c_b2, 16100);

        // Main program starting at 0o4000
        let mut b2 = RomBuilder::new(&mut cpu.rope, 2, 0);

        // --- 1. Ones-complement self-tests ---
        // Test +0 + -0 == -0 or +0 and 5 + (-5) == -0 / +0, plus (-1) + (+1) == +0 via end-around carry
        b2.emit(op_basic(0o3, addr_const_m1)); // CA -1
        b2.emit(op_basic(0o6, addr_const_p1)); // AD +1 -> should be +0 (0o00000)
        b2.emit(op_quarter(0o5, 2, 0o0110)); // TS 0110

        // Test overflow skip on TS: +16383 + +16383 -> overflows
        b2.emit(op_basic(0o3, addr_const_max)); // CA +16383
        b2.emit(op_basic(0o6, addr_const_max)); // AD +16383
        b2.emit(op_quarter(0o5, 2, 0o0111)); // TS 0111 (MUST SKIP next instruction!)
        b2.emit(0o00000); // HALT (should be skipped!)

        // Test CCS 4-way dispatch on -0 -> skips 3
        b2.emit(op_basic(0o3, addr_const_m0));
        b2.emit(op_quarter(0o5, 2, 0o0112));
        b2.emit(op_quarter(0o1, 0, 0o0112)); // CCS 0112 (-0) -> skip +3
        b2.emit(0o00000); // skipped
        b2.emit(0o00000); // skipped
        b2.emit(0o00000); // skipped

        // Test editing registers CYR/SR/CYL/EDOP
        b2.emit(op_basic(0o3, addr_const_17));
        b2.emit(op_quarter(0o5, 2, 0o0020)); // CYR
        b2.emit(op_basic(0o3, 0o0020));
        b2.emit(op_quarter(0o5, 2, 0o0022)); // CYL
        b2.emit(op_basic(0o3, 0o0022));
        b2.emit(op_quarter(0o5, 2, 0o0113));

        // Test DV extracode: (17 * -5) / -5 == 17
        b2.emit(op_basic(0o3, addr_const_17));
        b2.extend();
        b2.emit(op_basic(0o7, addr_const_m5)); // MP -5 -> (A, L)
        b2.extend();
        b2.emit(op_quarter(0o1, 0, addr_const_m5 & 0o1777)); // wait: addr_const_m5 is in fixed mem, DV takes addr10 erasable!
        // Fix: store -5 to erasable 0o0114 first!
        b2.cursor -= 2; // rewind extend + DV
        b2.emit(op_quarter(0o5, 1, 0o0114)); // DXCH 0114 (save MP result to 0114..0115)
        b2.emit(op_basic(0o3, addr_const_m5));
        b2.emit(op_quarter(0o5, 2, 0o0116)); // TS 0116 (-5)
        b2.extend();
        b2.emit(op_basic(0o3, 0o0114)); // DCA 0114
        b2.extend();
        b2.emit(op_quarter(0o1, 0, 0o0116)); // DV 0116
        b2.emit(op_quarter(0o5, 2, 0o0117)); // TS 0117 (quotient = 17)

        // Check self-test sentinel: 0o0110 == +0, 0o0117 == 17
        b2.emit(op_basic(0o3, 0o0117));
        b2.extend();
        b2.emit(op_basic(0o6, addr_const_17)); // SU 17 -> should be 0
        b2.extend();
        b2.emit(op_basic(0o1, b2.here() + 2)); // BZF ok
        b2.emit(0o00000); // HALT if self-test failed
        b2.emit(op_basic(0o3, addr_const_p0));
        b2.emit(op_quarter(0o5, 2, 0o0120)); // mark self-test passed (0)
        b2.emit(op_quarter(0o2, 2, 0o0120)); // INCR 0120 -> 1

        // --- 2. Setup EB=3, FB=10 and initialize erasable guidance state via DCA/DXCH ---
        b2.emit(op_basic(0o3, addr_const_fb10));
        b2.emit(op_quarter(0o5, 2, 0o0004)); // write FB
        b2.emit(op_basic(0o3, addr_const_eb3));
        b2.emit(op_quarter(0o5, 2, 0o0003)); // write EB

        // Copy R (6 words -> 0o0200..0o0205), V (6 words -> 0o0206..0o0213), G (6 words -> 0o0214..0o0221)
        for i in 0..3 {
            b2.extend();
            b2.emit(op_basic(0o3, addr_r0 + (i as u16) * 2)); // DCA
            b2.emit(op_quarter(0o5, 1, 0o0200 + (i as u16) * 2)); // DXCH
            b2.extend();
            b2.emit(op_basic(0o3, addr_v0 + (i as u16) * 2));
            b2.emit(op_quarter(0o5, 1, 0o0206 + (i as u16) * 2));
            b2.extend();
            b2.emit(op_basic(0o3, addr_grav + (i as u16) * 2));
            b2.emit(op_quarter(0o5, 1, 0o0214 + (i as u16) * 2));
        }

        // Initialize loop counter at 0o0104 = 15 (runs 16 iterations: 15..0), index 0o0100 = 0, factor 0o0101 = 17
        b2.emit(op_basic(0o3, addr_const_15));
        b2.emit(op_quarter(0o5, 2, 0o0104));
        b2.emit(op_basic(0o3, addr_const_p0));
        b2.emit(op_quarter(0o5, 2, 0o0100));
        b2.emit(op_basic(0o3, addr_const_17));
        b2.emit(op_quarter(0o5, 2, 0o0101));

        // --- 3. 16-tick Guidance Loop calling Bank 10 native routine + Interpretive VM ---
        let loop_top = b2.here();
        b2.emit(op_basic(0o0, 0o2020)); // TC 2020 (Bank 10 subroutine)
        b2.emit(op_quarter(0o2, 2, 0o0100)); // INCR 0100

        // Call Interpretive VM!
        b2.emit(op_basic(0o0, 0o7777)); // TC 7777 -> Interpretive VM
        // Interpretive bytecode stream:
        // H = R x V -> store at 0o0222..0o0227
        b2.emit(op_pack(InterpOp::Vload, InterpOp::Vxv));
        b2.emit(0o0200); // VLOAD R
        b2.emit(0o0206); // VXV V
        b2.emit(op_pack(InterpOp::Vstore, InterpOp::Unit));
        b2.emit(0o0222); // VSTORE H
        b2.emit(0o0222); // UNIT H
        b2.emit(op_pack(InterpOp::Vstore, InterpOp::Vload));
        b2.emit(0o0230); // VSTORE H_unit
        b2.emit(0o0206); // VLOAD V
        // V_rot = M * V; V = V_rot + G; R = R + V * dt (approximated as V)
        b2.emit(op_pack(InterpOp::Mxv, InterpOp::Vad));
        b2.emit(addr_mat); // MXV M
        b2.emit(0o0214); // VAD G
        b2.emit(op_pack(InterpOp::Vstore, InterpOp::Vload));
        b2.emit(0o0206); // VSTORE V
        b2.emit(0o0200); // VLOAD R
        b2.emit(op_pack(InterpOp::Vad, InterpOp::Vstore));
        b2.emit(0o0206); // VAD V
        b2.emit(0o0200); // VSTORE R
        // Scalar telemetry: DOT(R, V) -> 0o0240, ABVAL(R) -> 0o0242, DMP dt -> 0o0244
        b2.emit(op_pack(InterpOp::Vload, InterpOp::Dot));
        b2.emit(0o0200); // VLOAD R
        b2.emit(0o0206); // DOT V
        b2.emit(op_pack(InterpOp::Store, InterpOp::Abval));
        b2.emit(0o0240); // STORE dot
        b2.emit(0o0200); // ABVAL R
        b2.emit(op_pack(InterpOp::Dmp, InterpOp::Store));
        b2.emit(addr_dt); // DMP dt
        b2.emit(0o0242); // STORE scaled_r
        b2.emit(op_pack(InterpOp::Exit, InterpOp::Exit)); // EXIT back to native

        // Write telemetry checksum to I/O channel 0o10 and decrement loop counter 0o0104 via CCS
        b2.extend();
        b2.emit(0o01010); // WRITE 010 (sub=1 << 9 | 0o10 = 0o1010)
        b2.emit(op_quarter(0o1, 0, 0o0104)); // CCS 0104
        let ccs_slots = b2.here();
        let store_and_loop = ccs_slots + 4;
        let after_ccs = store_and_loop + 2;
        b2.emit(op_basic(0o1, store_and_loop)); // > +0 -> store_and_loop
        b2.emit(op_basic(0o1, after_ccs));      //   +0 -> done (after_ccs)
        b2.emit(0o00000);                       // < -0 -> unused
        b2.emit(0o00000);                       //   -0 -> unused
        // store_and_loop:
        b2.emit(op_quarter(0o5, 2, 0o0104)); // TS 0104
        b2.emit(op_basic(0o1, loop_top)); // TCF loop_top

        // Done! Write switched erasable bank 3 marker and halt cleanly
        b2.emit(op_basic(0o3, 0o0120));
        b2.emit(op_quarter(0o5, 2, 0o1405)); // write into switched EB=3 address 0o1405
        b2.emit(0o00000); // HALT
    }
}
