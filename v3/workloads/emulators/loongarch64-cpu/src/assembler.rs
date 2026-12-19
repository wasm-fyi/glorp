use crate::cpu::LoongCpu;
use crate::csr::{CSR_CRMD, CSR_EENTRY, CSR_ERA, CSR_PGDH, CSR_PGDL, CSR_PRMD, CSR_SAVE0};
use crate::mmu::{PTE_D, PTE_P, PTE_PLV_SHIFT, PTE_V, PTE_W};

struct La64Asm<'a> {
    cpu: &'a mut LoongCpu,
    pa: u64,
}

impl<'a> La64Asm<'a> {
    fn new(cpu: &'a mut LoongCpu, base_pa: u64) -> Self {
        Self { cpu, pa: base_pa }
    }

    fn emit(&mut self, w: u32) {
        self.cpu.write_pa_u32(self.pa, w);
        self.pa += 4;
    }

    fn r3(&mut self, top17: u32, rk: u32, rj: u32, rd: u32) {
        self.emit((top17 << 15) | ((rk & 31) << 10) | ((rj & 31) << 5) | (rd & 31));
    }

    fn r2i12(&mut self, top10: u32, si12: i32, rj: u32, rd: u32) {
        let imm = (si12 as u32) & 0xFFF;
        self.emit((top10 << 22) | (imm << 10) | ((rj & 31) << 5) | (rd & 31));
    }

    fn bstr(&mut self, is_ins: bool, msbd: u32, lsbd: u32, rj: u32, rd: u32) {
        let top6 = if is_ins { 0b000010u32 } else { 0b000011u32 };
        self.emit((top6 << 26) | ((msbd & 63) << 16) | ((lsbd & 63) << 10) | ((rj & 31) << 5) | (rd & 31));
    }

    fn csr(&mut self, csr_num: u16, rj: u32, rd: u32) {
        self.emit((0x04 << 24) | (((csr_num as u32) & 0x3FFF) << 10) | ((rj & 31) << 5) | (rd & 31));
    }

    fn br(&mut self, top6: u32, off_insns: i32, rj: u32, rd: u32) {
        let imm = (off_insns as u32) & 0xFFFF;
        self.emit((top6 << 26) | (imm << 10) | ((rj & 31) << 5) | (rd & 31));
    }

    fn ll_sc(&mut self, is_sc: bool, si14_words: i32, rj: u32, rd: u32) {
        let top8 = if is_sc { 0x23u32 } else { 0x22u32 };
        let imm = (si14_words as u32) & 0x3FFF;
        self.emit((top8 << 24) | (imm << 10) | ((rj & 31) << 5) | (rd & 31));
    }
}

pub const PA_BOOT: u64       = 0x01000;
pub const PA_TRAP: u64       = 0x02000;
pub const PA_USER_CODE: u64  = 0x10000;
pub const PA_USER_DATA: u64  = 0x20000;
pub const PA_KERN_DATA: u64  = 0x30000;

// 4-level page tables in physical RAM
const PA_PGDL_L3: u64 = 0x40000;
const PA_PGDL_L2: u64 = 0x41000;
const PA_PGDL_L1: u64 = 0x42000;
const PA_PGDL_L0: u64 = 0x43000;

const PA_PGDH_L3: u64 = 0x44000;
const PA_PGDH_L2: u64 = 0x45000;
const PA_PGDH_L1: u64 = 0x46000;
const PA_PGDH_L0: u64 = 0x47000;

// Virtual addresses:
// User space (bit 63 = 0 -> PGDL):
pub const VA_USER_CODE: u64 = 0x0000_0000_0001_0000;
pub const VA_USER_DATA: u64 = 0x0000_0000_0002_0000;
// Kernel space (bit 63 = 1 -> PGDH):
pub const VA_TRAP: u64      = 0xFFFF_FFFF_8000_2000;
pub const VA_KERN_DATA: u64 = 0xFFFF_FFFF_8003_0000;

fn map_4level(cpu: &mut LoongCpu, l3: u64, l2: u64, l1: u64, l0: u64, va: u64, pa: u64, plv: u64) {
    let i3 = (va >> 39) & 0x1FF;
    let i2 = (va >> 30) & 0x1FF;
    let i1 = (va >> 21) & 0x1FF;
    let i0 = (va >> 12) & 0x1FF;

    cpu.write_pa_u64(l3 + i3 * 8, l2);
    cpu.write_pa_u64(l2 + i2 * 8, l1);
    cpu.write_pa_u64(l1 + i1 * 8, l0);
    let pte = (pa & !0xFFF) | PTE_V | PTE_P | PTE_D | PTE_W | (plv << PTE_PLV_SHIFT);
    cpu.write_pa_u64(l0 + i0 * 8, pte);
}

pub fn load_guest_workload(cpu: &mut LoongCpu) {
    // 1. Populate 4-level page tables for both PGDL (user PLV=3) and PGDH (kernel PLV=0)
    // Identity-map PA_BOOT (0x1000) in PGDL (PLV=0) so enabling PG=1 before ERTN fetches cleanly.
    map_4level(cpu, PA_PGDL_L3, PA_PGDL_L2, PA_PGDL_L1, PA_PGDL_L0,
        PA_BOOT, PA_BOOT, 0);
    for page in 0..4u64 {
        map_4level(cpu, PA_PGDL_L3, PA_PGDL_L2, PA_PGDL_L1, PA_PGDL_L0,
            VA_USER_CODE + page * 0x1000, PA_USER_CODE + page * 0x1000, 3);
        map_4level(cpu, PA_PGDL_L3, PA_PGDL_L2, PA_PGDL_L1, PA_PGDL_L0,
            VA_USER_DATA + page * 0x1000, PA_USER_DATA + page * 0x1000, 3);
    }
    map_4level(cpu, PA_PGDH_L3, PA_PGDH_L2, PA_PGDH_L1, PA_PGDH_L0,
        VA_TRAP, PA_TRAP, 0);
    map_4level(cpu, PA_PGDH_L3, PA_PGDH_L2, PA_PGDH_L1, PA_PGDH_L0,
        VA_KERN_DATA, PA_KERN_DATA, 0);

    // Seed user data & vector buffers
    for i in 0..256u64 {
        cpu.write_pa_u64(PA_USER_DATA + i * 8, (i * 0x0103_0507_090B_0D0Fu64) ^ 0x55AA);
    }
    // Seed LSX 16-byte vectors at PA_USER_DATA + 0x800 (exact small integers for deterministic FMA)
    for k in 0..16u64 {
        cpu.write_pa_u32(PA_USER_DATA + 0x800 + k * 4, ((k % 7) + 1) as u32);
        cpu.write_pa_u32(PA_USER_DATA + 0x840 + k * 4, ((k % 5) + 2) as u32);
        cpu.write_pa_u32(PA_USER_DATA + 0x880 + k * 4, (k + 1) as u32);
    }

    // 2. Kernel Boot Stub at PA_BOOT (runs in PLV=0 DA=1):
    //    Sets PGDL, PGDH, EENTRY = VA_TRAP, ERA = VA_USER_CODE, PRMD = PLV3, enables PG, ERTN!
    cpu.gpr[10] = PA_PGDL_L3;
    cpu.gpr[11] = PA_PGDH_L3;
    cpu.gpr[12] = VA_TRAP;
    cpu.gpr[13] = VA_USER_CODE;
    cpu.gpr[14] = 0x10; // CRMD: PG=1, DA=0, PLV=0
    cpu.gpr[15] = 0x03; // PRMD: PPLV=3 (user mode!)
    cpu.gpr[16] = VA_USER_DATA;
    cpu.gpr[17] = VA_KERN_DATA;

    {
        let mut a = La64Asm::new(cpu, PA_BOOT);
        a.csr(CSR_PGDL, 1, 10);   // CSRWR r10 -> PGDL
        a.csr(CSR_PGDH, 1, 11);   // CSRWR r11 -> PGDH
        a.csr(CSR_EENTRY, 1, 12); // CSRWR r12 -> EENTRY
        a.csr(CSR_ERA, 1, 13);    // CSRWR r13 -> ERA
        a.csr(CSR_PRMD, 1, 15);   // CSRWR r15 -> PRMD (PLV=3)
        a.csr(CSR_CRMD, 1, 14);   // CSRWR r14 -> CRMD (PG=1)
        a.emit(0x0648_3800);      // ERTN -> jumps to VA_USER_CODE in PLV=3!
    }

    // 3. Kernel Trap Handler at PA_TRAP (mapped at VA_TRAP in PLV=0):
    //    Reads SAVE0, writes syscall telemetry into VA_KERN_DATA (via PGDH walk!),
    //    checks if r20 == 999 -> HALT; otherwise increments kernel counter and ERTN back to PLV3.
    {
        let mut a = La64Asm::new(cpu, PA_TRAP);
        a.csr(CSR_SAVE0, 1, 21);        // SAVE0 <-> r21
        a.r2i12(0x0A3, 0, 17, 22);      // LD.D r22, 0(r17) [VA_KERN_DATA]
        a.r2i12(0x00B, 1, 22, 22);      // ADDI.D r22, r22, 1
        a.r3(0x070C3, 21, 17, 23);      // AMADD.D r23, r17, r21 (atomic add in kernel!)
        a.r2i12(0x0A7, 8, 17, 22);      // ST.D r22, 8(r17)
        a.r2i12(0x00B, 0, 0, 24);       // r24 = 0
        a.r2i12(0x00B, 999, 0, 25);     // r25 = 999
        a.br(0x17, 2, 20, 25);          // BNE r20, r25, +2 (skip halt)
        a.emit(0x002A_7FFF);            // HALT!
        a.csr(CSR_SAVE0, 1, 21);        // restore r21
        a.emit(0x0648_3800);            // ERTN -> return to PLV3 user mode!
    }

    // 4. User-space Workload at PA_USER_CODE (mapped at VA_USER_CODE in PLV=3):
    //    Executes 80 iterations of bit-field BSTRINS.D / BSTRPICK.D, atomic AMADD/AMSWAP/LL/SC,
    //    LSX Relaxed-SIMD vector math, and periodic SYSCALL transitions into PLV0!
    {
        let mut a = La64Asm::new(cpu, PA_USER_CODE);
        a.r2i12(0x00B, 0, 0, 4);    // r4 = iter = 0
        a.r2i12(0x00B, 80, 0, 5);   // r5 = limit = 80
        a.r2i12(0x00B, 0, 0, 6);    // r6 = checksum acc

        // Set r18 = r16 + 0x800 (LSX vector base), r19 = r16 + 0x100 (atomic base)
        a.r2i12(0x00B, 0x400, 16, 18);
        a.r2i12(0x00B, 0x400, 18, 18);
        a.r2i12(0x00B, 0x100, 16, 19);

        // VLD vr1, 0(r18); VLD vr2, 64(r18); VLD vr3, 128(r18)
        a.r2i12(0x0B0, 0, 18, 1);
        a.r2i12(0x0B0, 64, 18, 2);
        a.r2i12(0x0B0, 128, 18, 3);

        let loop_pa = a.pa;
        // Load word from user data array: r7 = mem[r16 + (iter & 31)*8]
        a.r2i12(0x00D, 31, 4, 7);       // ANDI r7, r4, 31
        a.r2i12(0x00B, 3, 0, 8);        // r8 = 3
        a.r3(0x00031, 8, 7, 7);         // SLL.D r7, r7, r8 (*8)
        a.r3(0x00021, 16, 7, 7);        // ADD.D r7, r7, r16
        a.r2i12(0x0A3, 0, 7, 9);        // LD.D r9, 0(r7)

        // Bit-field BSTRPICK.D + BSTRINS.D packet header manipulation
        a.bstr(false, 23, 8, 9, 10);    // BSTRPICK.D r10, r9, 23..8
        a.bstr(true, 47, 32, 10, 9);    // BSTRINS.D  r9, r10, 47..32
        a.r3(0x0002B, 9, 6, 6);         // XOR r6, r6, r9
        a.r2i12(0x0A7, 0, 7, 9);        // ST.D r9, 0(r7)

        // Atomic AMADD.D & AMSWAP.D & LL.D/SC.D
        a.r2i12(0x00B, 7, 0, 21);       // r21 = 7
        a.r3(0x070C3, 21, 19, 22);      // AMADD.D r22, r19, r21
        a.r3(0x070C1, 22, 19, 23);      // AMSWAP.D r23, r19, r22
        a.ll_sc(false, 2, 19, 26);      // LL.D r26, 8(r19)
        a.r2i12(0x00B, 5, 26, 26);      // ADDI.D r26, r26, 5
        a.ll_sc(true, 2, 19, 26);       // SC.D r26, 8(r19)
        a.r3(0x00021, 26, 6, 6);        // ADD.D r6, r6, r26

        // LSX 128-bit Relaxed-SIMD operations
        a.r3(0x0E010, 2, 1, 3);         // VFMADD.S vr3, vr1, vr2
        a.r3(0x0E011, 2, 3, 4);         // VSHUF.B  vr4, vr3, vr2
        a.r3(0x0E012, 4, 1, 3);         // VBITSEL.V vr3, vr1, vr4
        a.r3(0x0E013, 2, 4, 3);         // VMADD.I8 vr3, vr4, vr2

        // Every 16 iterations, issue SYSCALL (r20 = 1) -> PLV3 -> PLV0 -> ERTN -> PLV3
        a.r2i12(0x00D, 15, 4, 27);      // ANDI r27, r4, 15
        a.br(0x17, 3, 27, 0);           // BNE r27, r0, +3
        a.r2i12(0x00B, 1, 0, 20);       // r20 = 1
        a.emit(0x002B_0000);            // SYSCALL

        // iter++ ; BLT r4, r5, loop_pa
        a.r2i12(0x00B, 1, 4, 4);
        let disp_insns = ((loop_pa as i64 - a.pa as i64) / 4) as i32;
        a.br(0x18, disp_insns, 4, 5);   // BLT r4, r5, loop_pa

        // Store final LSX vector vr3 to user data + 0x900
        a.r2i12(0x0B1, 256, 18, 3);
        // Final SYSCALL with r20 = 999 -> kernel HALT!
        a.r2i12(0x00B, 999, 0, 20);
        a.emit(0x002B_0000);
    }
}
