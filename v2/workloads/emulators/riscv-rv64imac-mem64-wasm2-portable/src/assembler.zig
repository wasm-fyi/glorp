/// RV64IMAC + RVC Guest OS & User-Mode Workload Assembler
const std = @import("std");
const mmu_mod = @import("mmu.zig");

const RAM_BASE = mmu_mod.RAM_BASE;
const PTE_V = mmu_mod.PTE_V;
const PTE_R = mmu_mod.PTE_R;
const PTE_W = mmu_mod.PTE_W;
const PTE_X = mmu_mod.PTE_X;
const PTE_U = mmu_mod.PTE_U;
const PTE_A = mmu_mod.PTE_A;
const PTE_D = mmu_mod.PTE_D;

// Physical layout inside 2 MiB RAM (base 0x8000_0000)
pub const PA_M_BOOT: u64 = 0x8000_0000;
pub const PA_S_CODE: u64 = 0x8000_2000;
pub const PA_PT_L2: u64 = 0x8001_0000;
pub const PA_PT_L1_KERN: u64 = 0x8001_1000;
pub const PA_PT_L0_KERN: u64 = 0x8001_2000;
pub const PA_PT_L1_USER: u64 = 0x8001_3000;
pub const PA_PT_L0_USER: u64 = 0x8001_4000;
pub const PA_U_CODE: u64 = 0x8002_0000;
pub const PA_U_STACK: u64 = 0x8003_0000;
pub const PA_U_DATA0: u64 = 0x8004_0000;
pub const PA_FREE_POOL: u64 = 0x8005_0000;

// Sv39 Virtual Address layout
// Kernel high half: VPN[2] = 0x100 -> 0xFFFF_FFC0_0000_0000
pub const VA_S_CODE: u64 = 0xFFFF_FFC0_0000_2000;
pub const VA_S_USER_L0: u64 = 0xFFFF_FFC0_0001_4000;
// User low half: VPN[2] = 0
pub const VA_U_CODE: u64 = 0x0000_0000_0001_0000;
pub const VA_U_STACK: u64 = 0x0000_0000_0002_0000;
pub const VA_U_DATA: u64 = 0x0000_0000_0003_0000;

pub const DEMAND_PAGES: usize = 8;

const Asm = struct {
    ram: []u8,
    base_pa: u64,
    off: usize,

    fn init(ram: []u8, pa: u64) Asm {
        return .{ .ram = ram, .base_pa = pa, .off = @intCast(pa - RAM_BASE) };
    }

    fn pos(self: *const Asm) u64 {
        return RAM_BASE + self.off;
    }

    fn emit32(self: *Asm, insn: u32) u64 {
        const at = self.pos();
        std.mem.writeInt(u32, self.ram[self.off..][0..4], insn, .little);
        self.off += 4;
        return at;
    }

    fn emit16(self: *Asm, insn: u16) u64 {
        const at = self.pos();
        std.mem.writeInt(u16, self.ram[self.off..][0..2], insn, .little);
        self.off += 2;
        return at;
    }

    fn r(self: *Asm, f7: u32, rs2: u32, rs1: u32, f3: u32, rd: u32, op: u32) void {
        _ = self.emit32((f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op);
    }

    fn i(self: *Asm, imm: i32, rs1: u32, f3: u32, rd: u32, op: u32) void {
        const uu: u32 = @bitCast(imm);
        _ = self.emit32(((uu & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op);
    }

    fn s(self: *Asm, imm: i32, rs2: u32, rs1: u32, f3: u32, op: u32) void {
        const uu: u32 = @bitCast(imm);
        _ = self.emit32((((uu >> 5) & 0x7F) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((uu & 0x1F) << 7) | op);
    }

    fn u(self: *Asm, imm20: u32, rd: u32, op: u32) void {
        _ = self.emit32((imm20 & 0xFFFF_F000) | (rd << 7) | op);
    }

    fn encB(off: i32, rs2: u32, rs1: u32, f3: u32) u32 {
        const uu: u32 = @bitCast(off);
        return (((uu >> 12) & 1) << 31) |
            (((uu >> 5) & 0x3F) << 25) |
            (rs2 << 20) |
            (rs1 << 15) |
            (f3 << 12) |
            (((uu >> 1) & 0xF) << 8) |
            (((uu >> 11) & 1) << 7) |
            0x63;
    }

    fn branchTo(self: *Asm, f3: u32, rs1: u32, rs2: u32, target_pa: u64) void {
        const cur = self.pos();
        const diff: i32 = @intCast(@as(i64, @bitCast(target_pa -% cur)));
        _ = self.emit32(encB(diff, rs2, rs1, f3));
    }

    fn branchPlaceholder(self: *Asm, f3: u32, rs1: u32, rs2: u32) u64 {
        return self.emit32(encB(0, rs2, rs1, f3));
    }

    fn patchBranch(self: *Asm, at_pa: u64, target_pa: u64) void {
        const off_idx: usize = @intCast(at_pa - RAM_BASE);
        const orig = std.mem.readInt(u32, self.ram[off_idx..][0..4], .little);
        const rs2 = (orig >> 20) & 0x1F;
        const rs1 = (orig >> 15) & 0x1F;
        const f3 = (orig >> 12) & 7;
        const diff: i32 = @intCast(@as(i64, @bitCast(target_pa -% at_pa)));
        std.mem.writeInt(u32, self.ram[off_idx..][0..4], encB(diff, rs2, rs1, f3), .little);
    }

    // Load exact 64-bit constant into rd (always deterministic sequence)
    fn li64(self: *Asm, rd: u32, val: u64) void {
        const lo12: i32 = @as(i32, @bitCast(@as(u32, @truncate(val)) << 20)) >> 20;
        const rem1 = val -% @as(u64, @bitCast(@as(i64, lo12)));
        const mid20_raw: u32 = @truncate(rem1 >> 12);
        const mid20_s: i32 = @as(i32, @bitCast(mid20_raw << 12)) >> 12;
        const hi32 = (rem1 -% (@as(u64, @bitCast(@as(i64, mid20_s))) << 12)) >> 32;

        if (hi32 == 0 and mid20_s == 0) {
            self.i(lo12, 0, 0, rd, 0x13); // addi rd, x0, lo12
            return;
        }
        if (hi32 == 0 or hi32 == 0xFFFF_FFFF) {
            // Fits in signed 32-bit!
            const u32_val: u32 = @truncate(val);
            const lo: i32 = @as(i32, @bitCast(u32_val << 20)) >> 20;
            const hi: u32 = u32_val -% @as(u32, @bitCast(lo));
            if (hi != 0) {
                self.u(hi, rd, 0x37); // lui
                if (lo != 0) self.i(lo, rd, 0, rd, 0x1B); // addiw
            } else {
                self.i(lo, 0, 0, rd, 0x13);
            }
            return;
        }
        // Full 64-bit load: build upper 32 bits in rd, shift left 11+11+10, add chunks
        const upper32: u32 = @truncate(val >> 32);
        const u_lo: i32 = @as(i32, @bitCast(upper32 << 20)) >> 20;
        const u_hi: u32 = upper32 -% @as(u32, @bitCast(u_lo));
        self.u(u_hi, rd, 0x37);
        if (u_lo != 0) self.i(u_lo, rd, 0, rd, 0x1B);
        // Shift left 11 and add bits [31:21]
        self.i(11, rd, 1, rd, 0x13);
        const c1: i32 = @intCast((val >> 21) & 0x7FF);
        if (c1 != 0) self.i(c1, rd, 6, rd, 0x13); // ori
        self.i(11, rd, 1, rd, 0x13);
        const c2: i32 = @intCast((val >> 10) & 0x7FF);
        if (c2 != 0) self.i(c2, rd, 6, rd, 0x13);
        self.i(10, rd, 1, rd, 0x13);
        const c3: i32 = @intCast(val & 0x3FF);
        if (c3 != 0) self.i(c3, rd, 6, rd, 0x13);
    }

    fn csrw(self: *Asm, csr: i32, rs1: u32) void {
        self.i(csr, rs1, 1, 0, 0x73);
    }

    fn csrr(self: *Asm, rd: u32, csr: i32) void {
        self.i(csr, 0, 2, rd, 0x73);
    }

    // Compressed RVC emitters
    fn c_addi(self: *Asm, rd: u32, imm6: i32) void {
        const u6v: u32 = @bitCast(imm6);
        const insn: u16 = @truncate((0 << 13) | (((u6v >> 5) & 1) << 12) | ((rd & 0x1F) << 7) | ((u6v & 0x1F) << 2) | 1);
        _ = self.emit16(insn);
    }

    fn c_li(self: *Asm, rd: u32, imm6: i32) void {
        const u6v: u32 = @bitCast(imm6);
        const insn: u16 = @truncate((2 << 13) | (((u6v >> 5) & 1) << 12) | ((rd & 0x1F) << 7) | ((u6v & 0x1F) << 2) | 1);
        _ = self.emit16(insn);
    }

    fn c_add(self: *Asm, rd: u32, rs2: u32) void {
        const insn: u16 = @truncate((4 << 13) | (1 << 12) | ((rd & 0x1F) << 7) | ((rs2 & 0x1F) << 2) | 2);
        _ = self.emit16(insn);
    }

    fn c_xor(self: *Asm, rd_p: u32, rs2_p: u32) void {
        const insn: u16 = @truncate((4 << 13) | (3 << 10) | (((rd_p - 8) & 7) << 7) | (1 << 5) | (((rs2_p - 8) & 7) << 2) | 1);
        _ = self.emit16(insn);
    }

    fn c_slli(self: *Asm, rd: u32, shamt: u32) void {
        const insn: u16 = @truncate((0 << 13) | (((shamt >> 5) & 1) << 12) | ((rd & 0x1F) << 7) | ((shamt & 0x1F) << 2) | 2);
        _ = self.emit16(insn);
    }

    fn c_srli(self: *Asm, rd_p: u32, shamt: u32) void {
        const insn: u16 = @truncate((4 << 13) | (((shamt >> 5) & 1) << 12) | (0 << 10) | (((rd_p - 8) & 7) << 7) | ((shamt & 0x1F) << 2) | 1);
        _ = self.emit16(insn);
    }

    fn c_ld(self: *Asm, rd_p: u32, rs1_p: u32, off8: u32) void {
        const insn: u16 = @truncate((3 << 13) | (((off8 >> 3) & 7) << 10) | (((rs1_p - 8) & 7) << 7) | (((off8 >> 6) & 3) << 5) | (((rd_p - 8) & 7) << 2) | 0);
        _ = self.emit16(insn);
    }

    fn c_sd(self: *Asm, rs2_p: u32, rs1_p: u32, off8: u32) void {
        const insn: u16 = @truncate((7 << 13) | (((off8 >> 3) & 7) << 10) | (((rs1_p - 8) & 7) << 7) | (((off8 >> 6) & 3) << 5) | (((rs2_p - 8) & 7) << 2) | 0);
        _ = self.emit16(insn);
    }

    fn c_bnez_to(self: *Asm, rs1_p: u32, target_pa: u64) void {
        const cur = self.pos();
        const diff: u32 = @bitCast(@as(i32, @intCast(@as(i64, @bitCast(target_pa -% cur)))));
        const insn: u16 = @truncate((7 << 13) |
            (((diff >> 8) & 1) << 12) |
            (((diff >> 3) & 3) << 10) |
            (((rs1_p - 8) & 7) << 7) |
            (((diff >> 6) & 3) << 5) |
            (((diff >> 1) & 3) << 3) |
            (((diff >> 5) & 1) << 2) | 1);
        _ = self.emit16(insn);
    }
};

fn writePte(ram: []u8, pt_pa: u64, idx: u64, target_pa: u64, flags: u64) void {
    const off: usize = @intCast((pt_pa + idx * 8) - RAM_BASE);
    const pte = ((target_pa >> 12) << 10) | flags;
    std.mem.writeInt(u64, ram[off..][0..8], pte, .little);
}

pub fn loadGuestSystem(ram: []u8) void {
    // 1. Construct 3-level Sv39 page tables in guest RAM
    // L2[0x100] -> L1_KERN (high half 0xFFFF_FFC0_0000_0000)
    writePte(ram, PA_PT_L2, 0x100, PA_PT_L1_KERN, PTE_V);
    writePte(ram, PA_PT_L1_KERN, 0, PA_PT_L0_KERN, PTE_V);
    // S-mode code page VA 0xFFFF_FFC0_0000_2000 (VPN0 = 2) -> PA_S_CODE
    writePte(ram, PA_PT_L0_KERN, 2, PA_S_CODE, PTE_V | PTE_R | PTE_X | PTE_A);
    // S-mode alias to User L0 PT: VA 0xFFFF_FFC0_0001_4000 (VPN0 = 0x14) -> PA_PT_L0_USER
    writePte(ram, PA_PT_L0_KERN, 0x14, PA_PT_L0_USER, PTE_V | PTE_R | PTE_W | PTE_A | PTE_D);

    // L2[0] -> L1_USER (low half 0x0000_0000_0000_0000)
    writePte(ram, PA_PT_L2, 0, PA_PT_L1_USER, PTE_V);
    writePte(ram, PA_PT_L1_USER, 0, PA_PT_L0_USER, PTE_V);
    // User code VA 0x10000 (VPN0 = 0x10) -> PA_U_CODE
    writePte(ram, PA_PT_L0_USER, 0x10, PA_U_CODE, PTE_V | PTE_R | PTE_X | PTE_U | PTE_A);
    // User stack VA 0x20000 (VPN0 = 0x20) -> PA_U_STACK
    writePte(ram, PA_PT_L0_USER, 0x20, PA_U_STACK, PTE_V | PTE_R | PTE_W | PTE_U | PTE_A | PTE_D);
    // User data page 0 VA 0x30000 (VPN0 = 0x30) -> PA_U_DATA0 (pages 0x31..0x37 deliberately UNMAPPED!)
    writePte(ram, PA_PT_L0_USER, 0x30, PA_U_DATA0, PTE_V | PTE_R | PTE_W | PTE_U | PTE_A | PTE_D);

    // 2. Assemble M-mode Boot Stub at PA_M_BOOT (0x8000_0000)
    {
        var a = Asm.init(ram, PA_M_BOOT);
        // Delegate ECALL_U (bit 8), FETCH/LOAD/STORE page faults (bits 12,13,15) to S-mode
        a.li64(5, (1 << 8) | (1 << 12) | (1 << 13) | (1 << 15));
        a.csrw(0x302, 5); // medeleg

        // Set satp = Sv39 (8 << 60) | ASID=1 (1 << 44) | PPN(PA_PT_L2)
        const satp_val: u64 = (@as(u64, 8) << 60) | (@as(u64, 1) << 44) | (PA_PT_L2 >> 12);
        a.li64(5, satp_val);
        a.csrw(0x180, 5); // satp
        _ = a.emit32(0x1200_0073); // sfence.vma x0, x0

        // Set mstatus.MPP = Supervisor (1 << 11), mepc = VA_S_CODE
        a.csrr(5, 0x300);
        a.li64(6, ~@as(u64, 3 << 11));
        a.r(0, 6, 5, 7, 5, 0x33); // and
        a.li64(6, 1 << 11);
        a.r(0, 6, 5, 6, 5, 0x33); // or
        a.csrw(0x300, 5);

        a.li64(5, VA_S_CODE);
        a.csrw(0x341, 5); // mepc
        _ = a.emit32(0x3020_0073); // mret -> jumps to S-mode @ VA_S_CODE!
    }

    // 3. Assemble S-mode Init & Demand-Paging Trap Handler at PA_S_CODE (VA_S_CODE)
    {
        var a = Asm.init(ram, PA_S_CODE);
        // S-mode boot entry at offset 0:
        // Set stvec = VA_S_CODE + 0x80 (trap handler)
        a.li64(5, VA_S_CODE + 0x80);
        a.csrw(0x105, 5); // stvec
        // Initialize sscratch = PA_FREE_POOL (bump allocator for demand-paged 4KB frames)
        a.li64(5, PA_FREE_POOL);
        a.csrw(0x140, 5); // sscratch
        // Set user stack pointer sp (x2) = VA_U_STACK + 0xF00
        a.li64(2, VA_U_STACK + 0xF00);
        // Clear sstatus.SPP (bit 8 = 0 -> U-mode)
        a.csrr(5, 0x100);
        a.li64(6, ~@as(u64, 1 << 8));
        a.r(0, 6, 5, 7, 5, 0x33);
        a.csrw(0x100, 5);
        // Set sepc = VA_U_CODE
        a.li64(5, VA_U_CODE);
        a.csrw(0x141, 5);
        _ = a.emit32(0x1020_0073); // sret -> enters U-mode @ VA_U_CODE!

        // Pad to offset 0x80 for S-mode trap handler
        while (a.pos() < PA_S_CODE + 0x80) {
            _ = a.emit32(0x0000_0013); // nop
        }

        // S-mode Trap Handler (uses t0..t4 = x5..x7, x28..x30 as kernel scratch)
        a.csrr(5, 0x142); // t0 = scause
        a.i(15, 0, 0, 6, 0x13); // t1 = 15 (Store Page Fault)
        const br_not_pf = a.branchPlaceholder(1, 5, 6); // bne t0, t1, check_ecall

        // --- Demand Paging Handler (scause == 15) ---
        a.csrr(6, 0x143); // t1 = stval (faulting VA)
        a.i(12, 6, 5, 6, 0x13); // srli t1, t1, 12
        a.i(0x1FF, 6, 7, 6, 0x13); // andi t1, t1, 0x1FF (VPN0)
        a.i(3, 6, 1, 6, 0x13); // slli t1, t1, 3 (byte offset in L0 PT)
        a.li64(7, VA_S_USER_L0);
        a.r(0, 6, 7, 0, 7, 0x33); // t2 = &L0_USER[VPN0]

        // Allocate next 4KB physical frame from sscratch
        a.csrr(28, 0x140); // t3 = next_free_pa
        a.li64(29, 0x1000);
        a.r(0, 29, 28, 0, 29, 0x33); // t4 = next_free_pa + 4096
        a.csrw(0x140, 29);

        // Build valid leaf PTE: ((pa >> 12) << 10) | PTE_V|R|W|U|A|D (0xD7)
        a.i(12, 28, 5, 28, 0x13); // srli t3, t3, 12
        a.i(10, 28, 1, 28, 0x13); // slli t3, t3, 10
        a.i(0xD7, 28, 6, 28, 0x13); // ori t3, t3, 0xD7
        a.s(0, 28, 7, 3, 0x23); // sd t3, 0(t2)
        _ = a.emit32(0x1200_0073); // sfence.vma
        _ = a.emit32(0x1020_0073); // sret (retries faulting user store!)

        // --- Syscall Handler (scause == 8, ECALL from U-mode) ---
        const check_ecall = a.pos();
        a.patchBranch(br_not_pf, check_ecall);
        a.i(93, 0, 0, 6, 0x13); // t1 = 93 (SYS_EXIT)
        const br_not_exit = a.branchPlaceholder(1, 17, 6); // bne a7, 93, sys_mix
        _ = a.emit32(0x0010_0073); // ebreak -> clean benchmark exit!

        const sys_mix = a.pos();
        a.patchBranch(br_not_exit, sys_mix);
        // Syscall 1: mix a0 (x10) with scause & sepc, advance sepc += 4, sret
        a.csrr(6, 0x141); // t1 = sepc
        a.r(0, 6, 10, 4, 10, 0x33); // a0 ^= sepc
        a.li64(7, 0x9E37_79B9_7F4A_7C15);
        a.r(1, 7, 10, 0, 10, 0x33); // mul a0, a0, golden
        a.i(4, 6, 0, 6, 0x13); // sepc += 4
        a.csrw(0x141, 6);
        _ = a.emit32(0x1020_0073); // sret
    }

    // 4. Assemble User-Mode RV64IMAC + RVC Workload at PA_U_CODE (VA_U_CODE)
    // Registers used:
    //   s0 (x8)  = VA_U_DATA base (0x30000)
    //   s1 (x9)  = current pointer
    //   a0 (x10) = running 64-bit state / final return value
    //   a1 (x11) = page index / loop counter
    //   a2 (x12) = word counter within page
    //   a3 (x13) = scratch / multiplier
    //   a4 (x14) = scratch
    //   a5 (x15) = scratch
    //   a6 (x16) = atomic scratch / CAS target
    //   a7 (x17) = syscall number
    {
        var a = Asm.init(ram, PA_U_CODE);
        a.li64(8, VA_U_DATA); // s0 = 0x30000
        a.li64(10, 0x243F_6A88_85A3_08D3); // a0 = initial seed
        a.li64(13, 0x6364_1362_2384_6793); // a3 = LCG/mix multiplier
        a.c_li(11, 0); // a1 = page = 0 (compressed RVC!)

        // === Phase 1: Fill 8 virtual 4KB pages (triggers 7 real Sv39 Store Page Faults!) ===
        // 64 u64 words per page = 512 u64 words total
        const page_loop = a.pos();
        // s1 (x9) = s0 + (a1 << 12)
        a.i(12, 11, 1, 9, 0x13);
        a.c_add(9, 8); // compressed RVC!

        a.li64(12, 64); // a2 = 64 words per page
        const word_loop = a.pos();
        // RV64M: mul, mulhu, divu, remu, mulw + RVC compressed ops!
        a.r(1, 13, 10, 0, 14, 0x33); // mul a4, a0, a3
        a.r(1, 13, 10, 3, 15, 0x33); // mulhu a5, a0, a3
        a.c_xor(14, 15); // compressed C.XOR a4, a5!
        a.c_addi(14, 17); // compressed C.ADDI a4, 17!
        a.c_slli(15, 5); // compressed C.SLLI a5, 5!
        a.c_srli(14, 3); // compressed C.SRLI a4, 3!
        a.c_add(10, 14); // compressed C.ADD a0, a4!
        a.c_xor(10, 15); // compressed C.XOR a0, a5!
        // RV64M divu/remu + 32-bit W-op (mulw)
        a.i(97, 11, 0, 15, 0x13); // a5 = page + 97 (nonzero)
        a.r(1, 15, 10, 5, 14, 0x33); // divu a4, a0, a5
        a.r(1, 15, 10, 7, 15, 0x33); // remu a5, a0, a5
        a.r(1, 15, 14, 0, 14, 0x3B); // mulw a4, a4, a5
        a.c_xor(10, 14);

        // Compressed C.SD a0, 0(s1) -> triggers Sv39 Store Page Fault on first store to pages 1..7!
        a.c_sd(10, 9, 0);
        a.c_addi(9, 8); // s1 += 8 (compressed!)
        a.c_addi(12, -1); // a2 -= 1 (compressed!)
        a.c_bnez_to(12, word_loop); // compressed C.BNEZ!

        // Invoke S-mode ECALL (syscall 1) once per page
        a.c_li(17, 1);
        _ = a.emit32(0x0000_0073); // ecall

        a.c_addi(11, 1); // page++
        a.i(DEMAND_PAGES, 0, 0, 15, 0x13);
        a.branchTo(1, 11, 15, page_loop); // bne a1, 8, page_loop

        // === Phase 2: RV64A Atomic LR.D/SC.D CAS loop + AMOADD/AMOXOR/AMOMAX/AMOSWAP ===
        // Target atomic cells at VA_U_DATA + 0x1000 .. + 0x7000
        a.c_li(11, 0); // i = 0..63
        const amo_loop = a.pos();
        // s1 = VA_U_DATA + ((i & 7) << 12) + ((i & 31) << 3)
        a.i(7, 11, 7, 14, 0x13);
        a.i(12, 14, 1, 14, 0x13);
        a.i(31, 11, 7, 15, 0x13);
        a.i(3, 15, 1, 15, 0x13);
        a.r(0, 15, 14, 0, 9, 0x33);
        a.c_add(9, 8);

        // Lock-free LR.D / SC.D retry loop on 0(s1)
        const cas_retry = a.pos();
        // lr.d a4, (s1): funct5=0x02, rs2=0, rs1=9, f3=3, rd=14, op=0x2F
        a.r(0x02 << 2, 0, 9, 3, 14, 0x2F);
        a.c_xor(14, 10);
        a.c_addi(14, 29);
        // sc.d a5, a4, (s1): funct5=0x03, rs2=14, rs1=9, f3=3, rd=15, op=0x2F
        a.r(0x03 << 2, 14, 9, 3, 15, 0x2F);
        a.c_bnez_to(15, cas_retry);

        // AMOADD.D, AMOXOR.D, AMOMAX.D, AMOSWAP.W on adjacent slots
        a.c_addi(9, 8);
        a.r(0x00 << 2, 10, 9, 3, 14, 0x2F); // amoadd.d a4, a0, (s1)
        a.c_xor(10, 14);
        a.r(0x04 << 2, 14, 9, 3, 15, 0x2F); // amoxor.d a5, a4, (s1)
        a.c_add(10, 15);
        a.r(0x14 << 2, 10, 9, 3, 14, 0x2F); // amomax.d a4, a0, (s1)
        a.c_xor(10, 14);
        a.r(0x01 << 2, 10, 9, 2, 15, 0x2F); // amoswap.w a5, a0, (s1)
        a.c_add(10, 15);

        a.c_addi(11, 1);
        a.i(64, 0, 0, 15, 0x13);
        a.branchTo(1, 11, 15, amo_loop);

        // === Phase 3: Read back all 8 demand-paged 4KB pages via compressed C.LD & reduce ===
        a.c_li(11, 0);
        const sum_page = a.pos();
        a.i(12, 11, 1, 9, 0x13);
        a.c_add(9, 8);
        a.li64(12, 64);
        const sum_word = a.pos();
        a.c_ld(14, 9, 0); // compressed C.LD a4, 0(s1)!
        a.c_xor(10, 14);
        a.r(1, 13, 10, 0, 10, 0x33); // mul a0, a0, a3
        a.c_srli(10, 7);
        a.c_add(10, 14);
        a.c_addi(9, 8);
        a.c_addi(12, -1);
        a.c_bnez_to(12, sum_word);

        a.c_addi(11, 1);
        a.i(DEMAND_PAGES, 0, 0, 15, 0x13);
        a.branchTo(1, 11, 15, sum_page);

        // Exit cleanly via ECALL (a7 = 93)
        a.li64(17, 93);
        _ = a.emit32(0x0000_0073); // ecall
    }
}
