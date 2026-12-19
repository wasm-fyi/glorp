const Cpu = @import("cpu.zig").Cpu;
const Bus = @import("bus.zig").Bus;

pub const R0: u5 = 0;
pub const AT: u5 = 1;
pub const V0: u5 = 2;
pub const V1: u5 = 3;
pub const A0: u5 = 4;
pub const A1: u5 = 5;
pub const A2: u5 = 6;
pub const A3: u5 = 7;
pub const T0: u5 = 8;
pub const T1: u5 = 9;
pub const T2: u5 = 10;
pub const T3: u5 = 11;
pub const T4: u5 = 12;
pub const T5: u5 = 13;
pub const T6: u5 = 14;
pub const T7: u5 = 15;
pub const S0: u5 = 16;
pub const S1: u5 = 17;
pub const S2: u5 = 18;
pub const S3: u5 = 19;
pub const S4: u5 = 20;
pub const S5: u5 = 21;
pub const S6: u5 = 22;
pub const T8: u5 = 24;
pub const T9: u5 = 25;
pub const K0: u5 = 26;
pub const K1: u5 = 27;
pub const SP: u5 = 29;
pub const RA: u5 = 31;

const Asm = struct {
    const Fixup = struct {
        word_idx: u32,
        label_id: u5,
        is_jump: bool,
    };

    bus: *Bus,
    base_vaddr: u32,
    len: u32 = 0,
    labels: [32]u32 = @splat(0),
    fixups: [64]Fixup = undefined,
    num_fixups: usize = 0,

    fn emit(self: *Asm, word: u32) void {
        const addr = self.base_vaddr +% (self.len * 4);
        self.bus.write32(addr, word, false) catch unreachable;
        self.len += 1;
    }

    fn curAddr(self: *const Asm) u32 {
        return self.base_vaddr +% (self.len * 4);
    }

    fn mark(self: *Asm, id: u5) void {
        self.labels[id] = self.len;
    }

    fn rType(op: u6, rs: u5, rt: u5, rd: u5, shamt: u5, funct: u6) u32 {
        return (@as(u32, op) << 26) |
            (@as(u32, rs) << 21) |
            (@as(u32, rt) << 16) |
            (@as(u32, rd) << 11) |
            (@as(u32, shamt) << 6) |
            @as(u32, funct);
    }

    fn iType(op: u6, rs: u5, rt: u5, imm: i16) u32 {
        const uimm: u16 = @bitCast(imm);
        return (@as(u32, op) << 26) | (@as(u32, rs) << 21) | (@as(u32, rt) << 16) | @as(u32, uimm);
    }

    fn uType(op: u6, rs: u5, rt: u5, imm: u16) u32 {
        return (@as(u32, op) << 26) | (@as(u32, rs) << 21) | (@as(u32, rt) << 16) | @as(u32, imm);
    }

    fn nop(self: *Asm) void {
        self.emit(0);
    }
    fn sll(self: *Asm, rd: u5, rt: u5, sh: u5) void {
        self.emit(rType(0, 0, rt, rd, sh, 0x00));
    }
    fn srl(self: *Asm, rd: u5, rt: u5, sh: u5) void {
        self.emit(rType(0, 0, rt, rd, sh, 0x02));
    }
    fn sra(self: *Asm, rd: u5, rt: u5, sh: u5) void {
        self.emit(rType(0, 0, rt, rd, sh, 0x03));
    }
    fn jr(self: *Asm, rs: u5) void {
        self.emit(rType(0, rs, 0, 0, 0, 0x08));
    }
    fn jalr(self: *Asm, rd: u5, rs: u5) void {
        self.emit(rType(0, rs, 0, rd, 0, 0x09));
    }
    fn syscall(self: *Asm) void {
        self.emit(rType(0, 0, 0, 0, 0, 0x0C));
    }
    fn mfhi(self: *Asm, rd: u5) void {
        self.emit(rType(0, 0, 0, rd, 0, 0x10));
    }
    fn mflo(self: *Asm, rd: u5) void {
        self.emit(rType(0, 0, 0, rd, 0, 0x12));
    }
    fn multu(self: *Asm, rs: u5, rt: u5) void {
        self.emit(rType(0, rs, rt, 0, 0, 0x19));
    }
    fn divu(self: *Asm, rs: u5, rt: u5) void {
        self.emit(rType(0, rs, rt, 0, 0, 0x1B));
    }
    fn add(self: *Asm, rd: u5, rs: u5, rt: u5) void {
        self.emit(rType(0, rs, rt, rd, 0, 0x20));
    }
    fn addu(self: *Asm, rd: u5, rs: u5, rt: u5) void {
        self.emit(rType(0, rs, rt, rd, 0, 0x21));
    }
    fn subu(self: *Asm, rd: u5, rs: u5, rt: u5) void {
        self.emit(rType(0, rs, rt, rd, 0, 0x23));
    }
    fn andOp(self: *Asm, rd: u5, rs: u5, rt: u5) void {
        self.emit(rType(0, rs, rt, rd, 0, 0x24));
    }
    fn orOp(self: *Asm, rd: u5, rs: u5, rt: u5) void {
        self.emit(rType(0, rs, rt, rd, 0, 0x25));
    }
    fn xorOp(self: *Asm, rd: u5, rs: u5, rt: u5) void {
        self.emit(rType(0, rs, rt, rd, 0, 0x26));
    }
    fn slt(self: *Asm, rd: u5, rs: u5, rt: u5) void {
        self.emit(rType(0, rs, rt, rd, 0, 0x2A));
    }
    fn sltu(self: *Asm, rd: u5, rs: u5, rt: u5) void {
        self.emit(rType(0, rs, rt, rd, 0, 0x2B));
    }
    fn addiu(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x09, rs, rt, imm));
    }
    fn slti(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x0A, rs, rt, imm));
    }
    fn andi(self: *Asm, rt: u5, rs: u5, imm: u16) void {
        self.emit(uType(0x0C, rs, rt, imm));
    }
    fn ori(self: *Asm, rt: u5, rs: u5, imm: u16) void {
        self.emit(uType(0x0D, rs, rt, imm));
    }
    fn xori(self: *Asm, rt: u5, rs: u5, imm: u16) void {
        self.emit(uType(0x0E, rs, rt, imm));
    }
    fn lui(self: *Asm, rt: u5, imm: u16) void {
        self.emit(uType(0x0F, 0, rt, imm));
    }
    fn li(self: *Asm, rt: u5, val: u32) void {
        const hi: u16 = @truncate(val >> 16);
        const lo: u16 = @truncate(val);
        if (hi == 0) {
            self.ori(rt, R0, lo);
        } else {
            self.lui(rt, hi);
            if (lo != 0) self.ori(rt, rt, lo);
        }
    }

    fn lb(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x20, rs, rt, imm));
    }
    fn lh(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x21, rs, rt, imm));
    }
    fn lwl(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x22, rs, rt, imm));
    }
    fn lw(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x23, rs, rt, imm));
    }
    fn lbu(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x24, rs, rt, imm));
    }
    fn lwr(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x26, rs, rt, imm));
    }
    fn sb(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x28, rs, rt, imm));
    }
    fn swl(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x2A, rs, rt, imm));
    }
    fn sw(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x2B, rs, rt, imm));
    }
    fn swr(self: *Asm, rt: u5, rs: u5, imm: i16) void {
        self.emit(iType(0x2E, rs, rt, imm));
    }

    fn mfc0(self: *Asm, rt: u5, rd: u5) void {
        self.emit(rType(0x10, 0x00, rt, rd, 0, 0));
    }
    fn mtc0(self: *Asm, rt: u5, rd: u5) void {
        self.emit(rType(0x10, 0x04, rt, rd, 0, 0));
    }
    fn rfe(self: *Asm) void {
        self.emit(rType(0x10, 0x10, 0, 0, 0, 0x10));
    }

    fn beq(self: *Asm, rs: u5, rt: u5, label_id: u5) void {
        self.fixups[self.num_fixups] = .{ .word_idx = self.len, .label_id = label_id, .is_jump = false };
        self.num_fixups += 1;
        self.emit(iType(0x04, rs, rt, 0));
    }
    fn bne(self: *Asm, rs: u5, rt: u5, label_id: u5) void {
        self.fixups[self.num_fixups] = .{ .word_idx = self.len, .label_id = label_id, .is_jump = false };
        self.num_fixups += 1;
        self.emit(iType(0x05, rs, rt, 0));
    }
    fn blez(self: *Asm, rs: u5, label_id: u5) void {
        self.fixups[self.num_fixups] = .{ .word_idx = self.len, .label_id = label_id, .is_jump = false };
        self.num_fixups += 1;
        self.emit(iType(0x06, rs, 0, 0));
    }
    fn bgtz(self: *Asm, rs: u5, label_id: u5) void {
        self.fixups[self.num_fixups] = .{ .word_idx = self.len, .label_id = label_id, .is_jump = false };
        self.num_fixups += 1;
        self.emit(iType(0x07, rs, 0, 0));
    }
    fn j(self: *Asm, label_id: u5) void {
        self.fixups[self.num_fixups] = .{ .word_idx = self.len, .label_id = label_id, .is_jump = true };
        self.num_fixups += 1;
        self.emit(0x02 << 26);
    }
    fn jal(self: *Asm, label_id: u5) void {
        self.fixups[self.num_fixups] = .{ .word_idx = self.len, .label_id = label_id, .is_jump = true };
        self.num_fixups += 1;
        self.emit(0x03 << 26);
    }

    fn resolve(self: *Asm) void {
        for (self.fixups[0..self.num_fixups]) |fx| {
            const addr = self.base_vaddr +% (fx.word_idx * 4);
            var w = self.bus.read32(addr) catch unreachable;
            const target_idx = self.labels[fx.label_id];
            if (fx.is_jump) {
                const target_vaddr = self.base_vaddr +% (target_idx * 4);
                w |= ((target_vaddr >> 2) & 0x03FFFFFF);
            } else {
                const off: i32 = @as(i32, @intCast(target_idx)) - @as(i32, @intCast(fx.word_idx + 1));
                const off16: u16 = @bitCast(@as(i16, @intCast(off)));
                w |= @as(u32, off16);
            }
            self.bus.write32(addr, w, false) catch unreachable;
        }
    }
};

// Install exception handler at 0x80000080 handling Syscall(8), Ov(12), AdEL(4), and Int(0)
pub fn installExceptionHandler(cpu: *Cpu) void {
    var a = Asm{ .bus = &cpu.bus, .base_vaddr = 0x80000080 };
    // Save K0/K1-safe registers: inspect Cause (reg 13)
    a.mfc0(K0, 13); // K0 = Cause (delayed 1 cycle!)
    a.li(K1, 0x80040000); // delay slot: K1 -> exception stats struct in RAM
    a.andi(K0, K0, 0x7C); // ExcCode << 2
    a.srl(K0, K0, 2); // K0 = ExcCode

    // Increment total exception count at [K1 + 0]
    a.lw(T8, K1, 0);
    a.addiu(T9, R0, 8); // delay slot: 8 = Syscall
    a.addiu(T8, T8, 1);
    a.sw(T8, K1, 0);

    // Check BD bit (Cause[31]) -> if < 0, increment BD counter at [K1 + 16]
    a.mfc0(T8, 13);
    a.nop();
    a.bgtz(T8, 1);
    a.nop();
    a.beq(T8, R0, 1);
    a.nop();
    a.lw(T8, K1, 16);
    a.nop();
    a.addiu(T8, T8, 1);
    a.sw(T8, K1, 16);

    a.mark(1);
    // Branch on ExcCode == 8 (Syscall) -> label 2
    a.beq(K0, T9, 2);
    a.addiu(T9, R0, 12); // delay slot: 12 = Overflow
    // ExcCode == 12 (Overflow) -> label 3
    a.beq(K0, T9, 3);
    a.addiu(T9, R0, 4); // delay slot: 4 = AdEL
    // ExcCode == 4 (AdEL) -> label 4
    a.beq(K0, T9, 4);
    a.nop();

    // Default (Int=0): acknowledge MMIO timer IRQ (0x1F801008 bit 10 W1C), increment [K1+12]
    a.lw(T8, K1, 12);
    a.lui(T9, 0x1F80);
    a.addiu(T8, T8, 1);
    a.sw(T8, K1, 12);
    a.ori(T9, T9, 0x1008);
    a.lw(T8, T9, 0);
    a.nop();
    a.ori(T8, T8, 0x0400);
    a.sw(T8, T9, 0);
    a.mfc0(K0, 14); // EPC
    a.nop();
    a.jr(K0);
    a.rfe();

    // Label 2: Syscall -> increment [K1+4], advance EPC + 4
    a.mark(2);
    a.lw(T8, K1, 4);
    a.mfc0(K0, 14);
    a.addiu(T8, T8, 1);
    a.sw(T8, K1, 4);
    a.addiu(K0, K0, 4);
    a.jr(K0);
    a.rfe();

    // Label 3: Overflow -> increment [K1+8], if BD was set advance EPC + 8 to skip branch+delay, else EPC + 4
    a.mark(3);
    a.lw(T8, K1, 8);
    a.mfc0(K0, 14);
    a.addiu(T8, T8, 1);
    a.sw(T8, K1, 8);
    a.mfc0(T8, 13);
    a.nop();
    a.bgtz(T8, 5);
    a.addiu(K0, K0, 4); // delay slot: +4
    a.beq(T8, R0, 5);
    a.nop();
    a.addiu(K0, K0, 4); // extra +4 when BD=1 so we resume after the delay slot!
    a.mark(5);
    a.jr(K0);
    a.rfe();

    // Label 4: AdEL -> save BadVAddr to [K1+20], increment [K1+24], advance EPC + 4
    a.mark(4);
    a.mfc0(T8, 8); // BadVAddr
    a.lw(T9, K1, 24);
    a.sw(T8, K1, 20);
    a.addiu(T9, T9, 1);
    a.sw(T9, K1, 24);
    a.mfc0(K0, 14);
    a.nop();
    a.addiu(K0, K0, 4);
    a.jr(K0);
    a.rfe();

    a.resolve();
}

// Program 1: Load delay slot KAT + unaligned LWL/LWR/SWL/SWR + recursive Quicksort
pub fn loadProgramQuicksortAndUnaligned(cpu: *Cpu) u32 {
    // Seed 256 integers at 0x80020000
    var rng: u32 = 0x13572468;
    var i: u32 = 0;
    while (i < 256) : (i += 1) {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        const val: i32 = @bitCast((rng & 0xFFFF) -% 0x8000);
        cpu.bus.write32(0x80020000 +% (i * 4), @bitCast(val), false) catch unreachable;
    }

    // Seed 16 bytes unaligned source at 0x80030001
    var b: u32 = 0;
    while (b < 20) : (b += 1) {
        cpu.bus.write8(0x80030000 +% b, @truncate((b *% 37) +% 11), false) catch unreachable;
    }

    var a = Asm{ .bus = &cpu.bus, .base_vaddr = 0x80010000 };
    // Initialize SP = 0x800FFF00
    a.li(SP, 0x800FFF00);

    // 1) Load delay slot check:
    // S0 = 0x11223344, write S0 to [0x80030100], change S0 = 0xAABBCCDD,
    // LW S0, [0x80030100], immediately ADD S1, S0, R0 (must observe 0xAABBCCDD!), then ADD S2, S0, R0 (observes 0x11223344!)
    a.li(S0, 0x11223344);
    a.li(T0, 0x80030100);
    a.sw(S0, T0, 0);
    a.li(S0, 0xAABBCCDD);
    a.lw(S0, T0, 0);
    a.addu(S1, S0, R0); // in load delay slot: S1 must get 0xAABBCCDD!
    a.addu(S2, S0, R0); // after load delay slot: S2 must get 0x11223344!

    // 2) Unaligned LWL/LWR + SWL/SWR copy: load 32-bit words from 0x80030001, 0x80030005, 0x80030009
    //    and store unaligned to 0x80030203, 0x80030207, 0x8003020B
    a.li(T0, 0x80030000);
    a.li(T1, 0x80030200);
    a.lwl(T2, T0, 4); // offset +1..+4 little-endian: LWL at addr+3, LWR at addr+0
    a.lwr(T2, T0, 1);
    a.lwl(T3, T0, 8);
    a.lwr(T3, T0, 5);
    a.swl(T2, T1, 6); // store unaligned at +3..+6
    a.swr(T2, T1, 3);
    a.swl(T3, T1, 10);
    a.swr(T3, T1, 7);

    // 3) Call quicksort(base=0x80020000, lo=0, hi=255)
    a.li(A0, 0x80020000);
    a.ori(A1, R0, 0);
    a.ori(A2, R0, 255);
    a.jal(10); // qsort
    a.nop();

    // Halt marker
    a.mark(20);
    const halt_pc = a.curAddr();
    a.nop();

    // Label 10: qsort(a0=base, a1=lo, a2=hi)
    a.mark(10);
    a.slt(T0, A1, A2);
    a.beq(T0, R0, 19); // if lo >= hi return
    a.nop();

    // Prologue: push RA, S0, S1, S2, S3 (20 bytes)
    a.addiu(SP, SP, -24);
    a.sw(RA, SP, 20);
    a.sw(S0, SP, 16); // base
    a.sw(S1, SP, 12); // lo
    a.sw(S2, SP, 8); // hi
    a.sw(S3, SP, 4); // pivot idx

    a.addu(S0, A0, R0);
    a.addu(S1, A1, R0);
    a.addu(S2, A2, R0);

    // pivot = arr[hi]
    a.sll(T0, S2, 2);
    a.addu(T0, S0, T0);
    a.lw(T4, T0, 0); // T4 = pivot
    a.addu(S3, S1, R0); // i = lo
    a.addu(T1, S1, R0); // j = lo

    // Loop j < hi
    a.mark(11);
    a.slt(T0, T1, S2);
    a.beq(T0, R0, 13);
    a.nop();

    a.sll(T2, T1, 2);
    a.addu(T2, S0, T2);
    a.lw(T3, T2, 0); // T3 = arr[j]
    a.nop();
    a.slt(T0, T4, T3); // pivot < arr[j]?
    a.bne(T0, R0, 12); // if arr[j] > pivot skip swap
    a.nop();

    // swap arr[i] and arr[j]
    a.sll(T5, S3, 2);
    a.addu(T5, S0, T5);
    a.lw(T6, T5, 0);
    a.addiu(S3, S3, 1); // load delay slot!
    a.sw(T3, T5, 0);
    a.sw(T6, T2, 0);

    a.mark(12);
    a.j(11);
    a.addiu(T1, T1, 1); // branch delay slot: j++

    a.mark(13);
    // swap arr[i] and arr[hi]
    a.sll(T5, S3, 2);
    a.addu(T5, S0, T5);
    a.lw(T6, T5, 0);
    a.sll(T2, S2, 2);
    a.addu(T2, S0, T2);
    a.sw(T4, T5, 0);
    a.sw(T6, T2, 0);

    // qsort(base, lo, i - 1)
    a.addu(A0, S0, R0);
    a.addu(A1, S1, R0);
    a.jal(10);
    a.addiu(A2, S3, -1); // delay slot

    // qsort(base, i + 1, hi)
    a.addu(A0, S0, R0);
    a.addiu(A1, S3, 1);
    a.jal(10);
    a.addu(A2, S2, R0); // delay slot

    // Epilogue
    a.lw(S3, SP, 4);
    a.lw(S2, SP, 8);
    a.lw(S1, SP, 12);
    a.lw(S0, SP, 16);
    a.lw(RA, SP, 20);
    a.addiu(SP, SP, 24);
    a.mark(19);
    a.jr(RA);
    a.nop();

    a.resolve();
    return halt_pc;
}

// Program 2: 64-bit MULTU/DIVU modular arithmetic + COP0 Syscall, Ov in delay slot, AdEL, Timer IRQ
pub fn loadProgramArithmeticAndExceptions(cpu: *Cpu) u32 {
    installExceptionHandler(cpu);
    var a = Asm{ .bus = &cpu.bus, .base_vaddr = 0x80012000 };

    // Enable IEc (bit 0) and IM2 (bit 10) in COP0 SR
    a.li(T0, 0x0401);
    a.mtc0(T0, 12);
    // Program MMIO timer at 0x1F801000: target=80, ctrl=3 (enable + auto-reload)
    a.lui(T0, 0x1F80);
    a.ori(T0, T0, 0x1000);
    a.sw(R0, T0, 0);
    a.ori(T1, R0, 80);
    a.sw(T1, T0, 4);
    a.ori(T1, R0, 3);
    a.sw(T1, T0, 8);

    // 1) SYSCALL x2
    a.syscall();
    a.syscall();

    // 2) Signed ADD overflow inside a branch delay slot! (Tests Cause.BD + EPC recovery)
    a.li(T0, 0x7FFFFFFF);
    a.ori(T1, R0, 1);
    a.beq(R0, R0, 1); // taken branch
    a.add(T2, T0, T1); // delay slot traps with Ov!
    a.mark(1);

    // 3) Unaligned LW -> AdEL capturing BadVAddr = 0x80030002
    a.li(T3, 0x80030002);
    a.lw(T4, T3, 0);

    // 4) Modular exponentiation loop using MULTU / DIVU / MFHI / MFLO:
    //    Compute sum_{e=1..120} (base^e mod prime)
    a.li(S0, 1000000007); // prime modulus
    a.li(S1, 31337); // base
    a.ori(S2, R0, 1); // cur = 1
    a.ori(S3, R0, 0); // acc = 0
    a.ori(S4, R0, 1); // i = 1
    a.ori(S5, R0, 160); // limit = 160 (also triggers timer IRQ during execution!)

    a.mark(2);
    a.multu(S2, S1);
    a.mflo(T0); // tests multiplier pipeline interlock
    a.divu(T0, S0);
    a.mfhi(S2);
    a.addu(S3, S3, S2);
    a.addiu(S4, S4, 1);
    a.slt(T1, S5, S4);
    a.beq(T1, R0, 2);
    a.nop();

    // Store S3 at 0x80040020
    a.li(T0, 0x80040020);
    a.sw(S3, T0, 0);

    // Disable timer & interrupts cleanly
    a.mtc0(R0, 12);
    a.lui(T0, 0x1F80);
    a.ori(T0, T0, 0x1008);
    a.sw(R0, T0, 0);

    const halt_pc = a.curAddr();
    a.nop();
    a.resolve();
    return halt_pc;
}
