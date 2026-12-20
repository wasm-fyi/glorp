/// Complete 64-bit RISC-V RV64IMAC CPU core with Zicsr, Privileged M/S/U modes,
/// Trap Delegation, Atomic LR/SC/AMO, and RVC compressed instruction execution.
const mmu_mod = @import("mmu.zig");
const rvc = @import("rvc.zig");

const Mmu = mmu_mod.Mmu;
const PrivMode = mmu_mod.PrivMode;
const TranslateError = mmu_mod.TranslateError;

pub const CAUSE_ILLEGAL_INSN: u64 = 2;
pub const CAUSE_BREAKPOINT: u64 = 3;
pub const CAUSE_ECALL_U: u64 = 8;
pub const CAUSE_ECALL_S: u64 = 9;
pub const CAUSE_ECALL_M: u64 = 11;
pub const CAUSE_FETCH_PAGE_FAULT: u64 = 12;
pub const CAUSE_LOAD_PAGE_FAULT: u64 = 13;
pub const CAUSE_STORE_PAGE_FAULT: u64 = 15;

pub const Cpu = struct {
    x: [32]u64,
    pc: u64,
    priv: PrivMode,
    mmu: Mmu,

    // Privileged CSRs
    mstatus: u64,
    misa: u64,
    medeleg: u64,
    mideleg: u64,
    mie: u64,
    mtvec: u64,
    mscratch: u64,
    mepc: u64,
    mcause: u64,
    mtval: u64,
    mip: u64,

    stvec: u64,
    sscratch: u64,
    sepc: u64,
    scause: u64,
    stval: u64,
    satp: u64,

    // LR/SC reservation tracking
    res_valid: bool,
    res_addr: u64,

    // Execution metrics
    instr_count: u64,
    rvc_count: u64,
    mul_div_count: u64,
    amo_count: u64,
    lr_sc_count: u64,
    page_faults: u64,
    ecalls: u64,
    halted: bool,

    pub fn init(ram_buf: []u8, entry_pc: u64) Cpu {
        return Cpu{
            .x = @splat(0),
            .pc = entry_pc,
            .priv = .machine,
            .mmu = Mmu.init(ram_buf),
            .mstatus = 0x0000_000A_0000_0000, // UXL=2, SXL=2 (64-bit)
            .misa = (2 << 62) | (1 << 0) | (1 << 2) | (1 << 8) | (1 << 12) | (1 << 18) | (1 << 20), // RV64IMACSU
            .medeleg = 0,
            .mideleg = 0,
            .mie = 0,
            .mtvec = 0,
            .mscratch = 0,
            .mepc = 0,
            .mcause = 0,
            .mtval = 0,
            .mip = 0,
            .stvec = 0,
            .sscratch = 0,
            .sepc = 0,
            .scause = 0,
            .stval = 0,
            .satp = 0,
            .res_valid = false,
            .res_addr = 0,
            .instr_count = 0,
            .rvc_count = 0,
            .mul_div_count = 0,
            .amo_count = 0,
            .lr_sc_count = 0,
            .page_faults = 0,
            .ecalls = 0,
            .halted = false,
        };
    }

    inline fn setReg(self: *Cpu, rd: usize, val: u64) void {
        if (rd != 0) self.x[rd] = val;
    }

    inline fn sext32(v: u32) u64 {
        const s: i32 = @bitCast(v);
        return @bitCast(@as(i64, s));
    }

    inline fn sext16(v: u16) u64 {
        const s: i16 = @bitCast(v);
        return @bitCast(@as(i64, s));
    }

    inline fn sext8(v: u8) u64 {
        const s: i8 = @bitCast(v);
        return @bitCast(@as(i64, s));
    }

    fn raiseTrap(self: *Cpu, cause: u64, tval: u64) void {
        self.res_valid = false;
        if (cause == CAUSE_FETCH_PAGE_FAULT or cause == CAUSE_LOAD_PAGE_FAULT or cause == CAUSE_STORE_PAGE_FAULT) {
            self.page_faults += 1;
        }
        const delegate = self.priv != .machine and ((self.medeleg >> @as(u6, @truncate(cause))) & 1) != 0;
        if (delegate) {
            self.sepc = self.pc;
            self.scause = cause;
            self.stval = tval;
            // Save SIE -> SPIE, clear SIE, save priv -> SPP
            const sie = (self.mstatus >> 1) & 1;
            self.mstatus = (self.mstatus & ~@as(u64, (1 << 5) | (1 << 1) | (1 << 8))) |
                (sie << 5) |
                (@as(u64, if (self.priv == .supervisor) 1 else 0) << 8);
            self.priv = .supervisor;
            self.pc = self.stvec & ~@as(u64, 3);
        } else {
            self.mepc = self.pc;
            self.mcause = cause;
            self.mtval = tval;
            const mie_bit = (self.mstatus >> 3) & 1;
            self.mstatus = (self.mstatus & ~@as(u64, (1 << 7) | (1 << 3) | (3 << 11))) |
                (mie_bit << 7) |
                (@as(u64, @intFromEnum(self.priv)) << 11);
            self.priv = .machine;
            self.pc = self.mtvec & ~@as(u64, 3);
        }
    }

    fn handleTranslateErr(self: *Cpu, err: TranslateError, va: u64) void {
        const cause: u64 = switch (err) {
            TranslateError.FetchPageFault => CAUSE_FETCH_PAGE_FAULT,
            TranslateError.LoadPageFault => CAUSE_LOAD_PAGE_FAULT,
            TranslateError.StorePageFault => CAUSE_STORE_PAGE_FAULT,
            TranslateError.AccessFault => 5,
        };
        self.raiseTrap(cause, va);
    }

    fn fetch16(self: *Cpu, va: u64) TranslateError!u16 {
        const pa = try self.mmu.translate(va, .fetch, self.priv, self.satp, self.mstatus);
        return self.mmu.readPhys16(pa);
    }

    fn load8(self: *Cpu, va: u64) TranslateError!u8 {
        const pa = try self.mmu.translate(va, .load, self.priv, self.satp, self.mstatus);
        return self.mmu.readPhys8(pa);
    }

    fn load16(self: *Cpu, va: u64) TranslateError!u16 {
        const pa = try self.mmu.translate(va, .load, self.priv, self.satp, self.mstatus);
        return self.mmu.readPhys16(pa);
    }

    fn load32(self: *Cpu, va: u64) TranslateError!u32 {
        const pa = try self.mmu.translate(va, .load, self.priv, self.satp, self.mstatus);
        return self.mmu.readPhys32(pa);
    }

    fn load64(self: *Cpu, va: u64) TranslateError!u64 {
        const pa = try self.mmu.translate(va, .load, self.priv, self.satp, self.mstatus);
        return self.mmu.readPhys64(pa);
    }

    fn store8(self: *Cpu, va: u64, v: u8) TranslateError!void {
        const pa = try self.mmu.translate(va, .store, self.priv, self.satp, self.mstatus);
        if (self.res_valid and (pa & ~@as(u64, 7)) == (self.res_addr & ~@as(u64, 7))) {
            self.res_valid = false;
        }
        return self.mmu.writePhys8(pa, v);
    }

    fn store16(self: *Cpu, va: u64, v: u16) TranslateError!void {
        const pa = try self.mmu.translate(va, .store, self.priv, self.satp, self.mstatus);
        if (self.res_valid and (pa & ~@as(u64, 7)) == (self.res_addr & ~@as(u64, 7))) {
            self.res_valid = false;
        }
        return self.mmu.writePhys16(pa, v);
    }

    fn store32(self: *Cpu, va: u64, v: u32) TranslateError!void {
        const pa = try self.mmu.translate(va, .store, self.priv, self.satp, self.mstatus);
        if (self.res_valid and (pa & ~@as(u64, 7)) == (self.res_addr & ~@as(u64, 7))) {
            self.res_valid = false;
        }
        return self.mmu.writePhys32(pa, v);
    }

    fn store64(self: *Cpu, va: u64, v: u64) TranslateError!void {
        const pa = try self.mmu.translate(va, .store, self.priv, self.satp, self.mstatus);
        if (self.res_valid and (pa & ~@as(u64, 7)) == (self.res_addr & ~@as(u64, 7))) {
            self.res_valid = false;
        }
        return self.mmu.writePhys64(pa, v);
    }

    fn readCsr(self: *const Cpu, csr: u32) u64 {
        return switch (csr) {
            0x100 => self.mstatus & 0x0000_0003_000D_E122, // sstatus
            0x104 => self.mie & self.mideleg, // sie
            0x105 => self.stvec,
            0x140 => self.sscratch,
            0x141 => self.sepc,
            0x142 => self.scause,
            0x143 => self.stval,
            0x144 => self.mip & self.mideleg, // sip
            0x180 => self.satp,
            0x300 => self.mstatus,
            0x301 => self.misa,
            0x302 => self.medeleg,
            0x303 => self.mideleg,
            0x304 => self.mie,
            0x305 => self.mtvec,
            0x340 => self.mscratch,
            0x341 => self.mepc,
            0x342 => self.mcause,
            0x343 => self.mtval,
            0x344 => self.mip,
            0xB00, 0xC00 => self.instr_count, // mcycle / cycle
            0xB02, 0xC02 => self.instr_count, // minstret / instret
            else => 0,
        };
    }

    fn writeCsr(self: *Cpu, csr: u32, val: u64) void {
        switch (csr) {
            0x100 => {
                const mask: u64 = 0x0000_0000_000D_E122;
                self.mstatus = (self.mstatus & ~mask) | (val & mask);
            },
            0x105 => self.stvec = val,
            0x140 => self.sscratch = val,
            0x141 => self.sepc = val & ~@as(u64, 1),
            0x142 => self.scause = val,
            0x143 => self.stval = val,
            0x180 => {
                self.satp = val;
                self.mmu.flushTlb();
            },
            0x300 => self.mstatus = val,
            0x302 => self.medeleg = val,
            0x303 => self.mideleg = val,
            0x304 => self.mie = val,
            0x305 => self.mtvec = val,
            0x340 => self.mscratch = val,
            0x341 => self.mepc = val & ~@as(u64, 1),
            0x342 => self.mcause = val,
            0x343 => self.mtval = val,
            else => {},
        }
    }

    pub fn step(self: *Cpu) void {
        const cur_pc = self.pc;
        const lo16 = self.fetch16(cur_pc) catch |err| {
            self.handleTranslateErr(err, cur_pc);
            return;
        };

        var insn: u32 = 0;
        var next_pc: u64 = cur_pc +% 4;

        if ((lo16 & 3) != 3) {
            // 16-bit compressed RVC instruction!
            self.rvc_count += 1;
            next_pc = cur_pc +% 2;
            insn = rvc.expandRvc(lo16) orelse {
                self.raiseTrap(CAUSE_ILLEGAL_INSN, lo16);
                return;
            };
        } else {
            const hi16 = self.fetch16(cur_pc +% 2) catch |err| {
                self.handleTranslateErr(err, cur_pc +% 2);
                return;
            };
            insn = (@as(u32, hi16) << 16) | @as(u32, lo16);
        }

        self.instr_count += 1;
        const opcode = insn & 0x7F;
        const rd: usize = @intCast((insn >> 7) & 0x1F);
        const funct3 = (insn >> 12) & 7;
        const rs1: usize = @intCast((insn >> 15) & 0x1F);
        const rs2: usize = @intCast((insn >> 20) & 0x1F);
        const funct7 = insn >> 25;

        switch (opcode) {
            0x37 => {
                // LUI
                self.setReg(rd, sext32(insn & 0xFFFF_F000));
                self.pc = next_pc;
            },
            0x17 => {
                // AUIPC
                self.setReg(rd, cur_pc +% sext32(insn & 0xFFFF_F000));
                self.pc = next_pc;
            },
            0x6F => {
                // JAL
                const b20 = (insn >> 31) & 1;
                const b10_1 = (insn >> 21) & 0x3FF;
                const b11 = (insn >> 20) & 1;
                const b19_12 = (insn >> 12) & 0xFF;
                const raw = (b20 << 20) | (b19_12 << 12) | (b11 << 11) | (b10_1 << 1);
                const off: i64 = @as(i32, @bitCast(raw << 11)) >> 11;
                self.setReg(rd, next_pc);
                self.pc = cur_pc +% @as(u64, @bitCast(off));
            },
            0x67 => {
                // JALR
                const imm: i64 = @as(i32, @bitCast(insn)) >> 20;
                const target = (self.x[rs1] +% @as(u64, @bitCast(imm))) & ~@as(u64, 1);
                self.setReg(rd, next_pc);
                self.pc = target;
            },
            0x63 => {
                // Branches
                const b12 = (insn >> 31) & 1;
                const b10_5 = (insn >> 25) & 0x3F;
                const b4_1 = (insn >> 8) & 0xF;
                const b11 = (insn >> 7) & 1;
                const raw = (b12 << 12) | (b11 << 11) | (b10_5 << 5) | (b4_1 << 1);
                const off: i64 = @as(i32, @bitCast(raw << 19)) >> 19;
                const a = self.x[rs1];
                const b = self.x[rs2];
                const sa: i64 = @bitCast(a);
                const sb: i64 = @bitCast(b);
                const take = switch (funct3) {
                    0 => a == b,
                    1 => a != b,
                    4 => sa < sb,
                    5 => sa >= sb,
                    6 => a < b,
                    7 => a >= b,
                    else => false,
                };
                self.pc = if (take) cur_pc +% @as(u64, @bitCast(off)) else next_pc;
            },
            0x03 => {
                // Loads
                const imm: i64 = @as(i32, @bitCast(insn)) >> 20;
                const addr = self.x[rs1] +% @as(u64, @bitCast(imm));
                const val: u64 = switch (funct3) {
                    0 => sext8(self.load8(addr) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    }),
                    1 => sext16(self.load16(addr) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    }),
                    2 => sext32(self.load32(addr) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    }),
                    3 => self.load64(addr) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    },
                    4 => self.load8(addr) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    },
                    5 => self.load16(addr) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    },
                    6 => self.load32(addr) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    },
                    else => {
                        self.raiseTrap(CAUSE_ILLEGAL_INSN, insn);
                        return;
                    },
                };
                self.setReg(rd, val);
                self.pc = next_pc;
            },
            0x23 => {
                // Stores
                const raw = ((insn >> 25) << 5) | ((insn >> 7) & 0x1F);
                const imm: i64 = @as(i32, @bitCast(raw << 20)) >> 20;
                const addr = self.x[rs1] +% @as(u64, @bitCast(imm));
                const v = self.x[rs2];
                switch (funct3) {
                    0 => self.store8(addr, @truncate(v)) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    },
                    1 => self.store16(addr, @truncate(v)) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    },
                    2 => self.store32(addr, @truncate(v)) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    },
                    3 => self.store64(addr, v) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return;
                    },
                    else => {
                        self.raiseTrap(CAUSE_ILLEGAL_INSN, insn);
                        return;
                    },
                }
                self.pc = next_pc;
            },
            0x13 => {
                // OP-IMM (64-bit)
                const imm_s: i64 = @as(i32, @bitCast(insn)) >> 20;
                const imm: u64 = @bitCast(imm_s);
                const shamt: u6 = @truncate(insn >> 20);
                const a = self.x[rs1];
                const sa: i64 = @bitCast(a);
                const res: u64 = switch (funct3) {
                    0 => a +% imm,
                    1 => a << shamt,
                    2 => if (sa < imm_s) 1 else 0,
                    3 => if (a < imm) 1 else 0,
                    4 => a ^ imm,
                    5 => if ((insn & 0x4000_0000) != 0) @bitCast(sa >> shamt) else a >> shamt,
                    6 => a | imm,
                    7 => a & imm,
                    else => 0,
                };
                self.setReg(rd, res);
                self.pc = next_pc;
            },
            0x1B => {
                // OP-IMM-32 (RV64I W-ops)
                const imm_s: i32 = @as(i32, @bitCast(insn)) >> 20;
                const imm: u32 = @bitCast(imm_s);
                const shamt: u5 = @truncate(insn >> 20);
                const a: u32 = @truncate(self.x[rs1]);
                const sa: i32 = @bitCast(a);
                const res32: u32 = switch (funct3) {
                    0 => a +% imm,
                    1 => a << shamt,
                    5 => if ((insn & 0x4000_0000) != 0) @bitCast(sa >> shamt) else a >> shamt,
                    else => 0,
                };
                self.setReg(rd, sext32(res32));
                self.pc = next_pc;
            },
            0x33 => {
                // OP (RV64I + RV64M)
                const a = self.x[rs1];
                const b = self.x[rs2];
                const res = if (funct7 == 1) self.execMulDiv64(funct3, a, b) else blk: {
                    const sa: i64 = @bitCast(a);
                    const sb: i64 = @bitCast(b);
                    const sh: u6 = @truncate(b);
                    break :blk switch (funct3) {
                        0 => if (funct7 == 0x20) a -% b else a +% b,
                        1 => a << sh,
                        2 => if (sa < sb) @as(u64, 1) else 0,
                        3 => if (a < b) @as(u64, 1) else 0,
                        4 => a ^ b,
                        5 => if (funct7 == 0x20) @as(u64, @bitCast(sa >> sh)) else a >> sh,
                        6 => a | b,
                        7 => a & b,
                        else => 0,
                    };
                };
                self.setReg(rd, res);
                self.pc = next_pc;
            },
            0x3B => {
                // OP-32 (RV64I W + RV64M W)
                const a: u32 = @truncate(self.x[rs1]);
                const b: u32 = @truncate(self.x[rs2]);
                const res32 = if (funct7 == 1) self.execMulDiv32(funct3, a, b) else blk: {
                    const sa: i32 = @bitCast(a);
                    const sh: u5 = @truncate(b);
                    break :blk switch (funct3) {
                        0 => if (funct7 == 0x20) a -% b else a +% b,
                        1 => a << sh,
                        5 => if (funct7 == 0x20) @as(u32, @bitCast(sa >> sh)) else a >> sh,
                        else => 0,
                    };
                };
                self.setReg(rd, sext32(res32));
                self.pc = next_pc;
            },
            0x2F => {
                // RV64A Atomic Extension (LR/SC/AMO)
                if (self.execAtomic(insn, rd, rs1, rs2, funct3)) {
                    self.pc = next_pc;
                }
            },
            0x0F => {
                // FENCE / FENCE.I
                self.pc = next_pc;
            },
            0x73 => {
                // SYSTEM & Zicsr
                self.execSystem(insn, rd, rs1, funct3, next_pc);
            },
            else => {
                self.raiseTrap(CAUSE_ILLEGAL_INSN, insn);
            },
        }
    }

    fn execMulDiv64(self: *Cpu, funct3: u32, a: u64, b: u64) u64 {
        self.mul_div_count += 1;
        const sa: i64 = @bitCast(a);
        const sb: i64 = @bitCast(b);
        return switch (funct3) {
            0 => a *% b, // MUL
            1 => @bitCast(@as(i64, @truncate((@as(i128, sa) * @as(i128, sb)) >> 64))), // MULH
            2 => @bitCast(@as(i64, @truncate((@as(i128, sa) * @as(i128, b)) >> 64))), // MULHSU
            3 => @truncate((@as(u128, a) * @as(u128, b)) >> 64), // MULHU
            4 => blk: {
                // DIV
                if (b == 0) break :blk 0xFFFF_FFFF_FFFF_FFFF;
                if (sa == @as(i64, @bitCast(@as(u64, 0x8000_0000_0000_0000))) and sb == -1) break :blk a;
                break :blk @bitCast(@divTrunc(sa, sb));
            },
            5 => if (b == 0) 0xFFFF_FFFF_FFFF_FFFF else a / b, // DIVU
            6 => blk: {
                // REM
                if (b == 0) break :blk a;
                if (sa == @as(i64, @bitCast(@as(u64, 0x8000_0000_0000_0000))) and sb == -1) break :blk 0;
                break :blk @bitCast(@rem(sa, sb));
            },
            7 => if (b == 0) a else a % b, // REMU
            else => 0,
        };
    }

    fn execMulDiv32(self: *Cpu, funct3: u32, a: u32, b: u32) u32 {
        self.mul_div_count += 1;
        const sa: i32 = @bitCast(a);
        const sb: i32 = @bitCast(b);
        return switch (funct3) {
            0 => a *% b, // MULW
            4 => blk: {
                if (b == 0) break :blk 0xFFFF_FFFF;
                if (sa == @as(i32, @bitCast(@as(u32, 0x8000_0000))) and sb == -1) break :blk a;
                break :blk @bitCast(@divTrunc(sa, sb));
            },
            5 => if (b == 0) 0xFFFF_FFFF else a / b, // DIVUW
            6 => blk: {
                if (b == 0) break :blk a;
                if (sa == @as(i32, @bitCast(@as(u32, 0x8000_0000))) and sb == -1) break :blk 0;
                break :blk @bitCast(@rem(sa, sb));
            },
            7 => if (b == 0) a else a % b, // REMUW
            else => 0,
        };
    }

    fn execAtomic(self: *Cpu, insn: u32, rd: usize, rs1: usize, rs2: usize, funct3: u32) bool {
        const funct5 = insn >> 27;
        const addr = self.x[rs1];
        const is_64 = (funct3 == 3);

        if (funct5 == 0x02) {
            // LR.W / LR.D
            self.lr_sc_count += 1;
            const pa = self.mmu.translate(addr, .load, self.priv, self.satp, self.mstatus) catch |e| {
                self.handleTranslateErr(e, addr);
                return false;
            };
            const val: u64 = if (is_64)
                (self.mmu.readPhys64(pa) catch |e| {
                    self.handleTranslateErr(e, addr);
                    return false;
                })
            else
                sext32(self.mmu.readPhys32(pa) catch |e| {
                    self.handleTranslateErr(e, addr);
                    return false;
                });
            self.res_valid = true;
            self.res_addr = pa;
            self.setReg(rd, val);
            return true;
        }

        if (funct5 == 0x03) {
            // SC.W / SC.D
            self.lr_sc_count += 1;
            const pa = self.mmu.translate(addr, .store, self.priv, self.satp, self.mstatus) catch |e| {
                self.handleTranslateErr(e, addr);
                return false;
            };
            if (self.res_valid and self.res_addr == pa) {
                if (is_64) {
                    self.mmu.writePhys64(pa, self.x[rs2]) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return false;
                    };
                } else {
                    self.mmu.writePhys32(pa, @truncate(self.x[rs2])) catch |e| {
                        self.handleTranslateErr(e, addr);
                        return false;
                    };
                }
                self.res_valid = false;
                self.setReg(rd, 0); // success
            } else {
                self.res_valid = false;
                self.setReg(rd, 1); // failed
            }
            return true;
        }

        // AMO operations (require store permission for read-modify-write)
        self.amo_count += 1;
        const pa = self.mmu.translate(addr, .store, self.priv, self.satp, self.mstatus) catch |e| {
            self.handleTranslateErr(e, addr);
            return false;
        };

        if (is_64) {
            const old = self.mmu.readPhys64(pa) catch |e| {
                self.handleTranslateErr(e, addr);
                return false;
            };
            const src = self.x[rs2];
            const sold: i64 = @bitCast(old);
            const ssrc: i64 = @bitCast(src);
            const new_v: u64 = switch (funct5) {
                0x01 => src, // AMOSWAP.D
                0x00 => old +% src, // AMOADD.D
                0x04 => old ^ src, // AMOXOR.D
                0x0C => old & src, // AMOAND.D
                0x08 => old | src, // AMOOR.D
                0x10 => if (sold < ssrc) old else src, // AMOMIN.D
                0x14 => if (sold > ssrc) old else src, // AMOMAX.D
                0x18 => if (old < src) old else src, // AMOMINU.D
                0x1C => if (old > src) old else src, // AMOMAXU.D
                else => old,
            };
            self.mmu.writePhys64(pa, new_v) catch |e| {
                self.handleTranslateErr(e, addr);
                return false;
            };
            self.setReg(rd, old);
        } else {
            const old32 = self.mmu.readPhys32(pa) catch |e| {
                self.handleTranslateErr(e, addr);
                return false;
            };
            const src32: u32 = @truncate(self.x[rs2]);
            const sold: i32 = @bitCast(old32);
            const ssrc: i32 = @bitCast(src32);
            const new32: u32 = switch (funct5) {
                0x01 => src32,
                0x00 => old32 +% src32,
                0x04 => old32 ^ src32,
                0x0C => old32 & src32,
                0x08 => old32 | src32,
                0x10 => if (sold < ssrc) old32 else src32,
                0x14 => if (sold > ssrc) old32 else src32,
                0x18 => if (old32 < src32) old32 else src32,
                0x1C => if (old32 > src32) old32 else src32,
                else => old32,
            };
            self.mmu.writePhys32(pa, new32) catch |e| {
                self.handleTranslateErr(e, addr);
                return false;
            };
            self.setReg(rd, sext32(old32));
        }
        return true;
    }

    fn execSystem(self: *Cpu, insn: u32, rd: usize, rs1: usize, funct3: u32, next_pc: u64) void {
        if (funct3 == 0) {
            const funct7 = insn >> 25;
            if (funct7 == 0x09) {
                // SFENCE.VMA
                if (rs1 == 0) {
                    self.mmu.flushTlb();
                } else {
                    self.mmu.flushTlbVaddr(self.x[rs1]);
                }
                self.pc = next_pc;
                return;
            }
            switch (insn) {
                0x0000_0073 => {
                    // ECALL
                    self.ecalls += 1;
                    const cause: u64 = switch (self.priv) {
                        .user => CAUSE_ECALL_U,
                        .supervisor => CAUSE_ECALL_S,
                        .machine => CAUSE_ECALL_M,
                    };
                    self.raiseTrap(cause, 0);
                },
                0x0010_0073 => {
                    // EBREAK -> clean guest halt!
                    self.halted = true;
                    self.pc = next_pc;
                },
                0x3020_0073 => {
                    // MRET
                    const mpp: u2 = @truncate((self.mstatus >> 11) & 3);
                    const mpie = (self.mstatus >> 7) & 1;
                    self.mstatus = (self.mstatus & ~@as(u64, (1 << 3) | (3 << 11))) | (mpie << 3) | (1 << 7);
                    self.priv = switch (mpp) {
                        0 => .user,
                        1 => .supervisor,
                        else => .machine,
                    };
                    self.pc = self.mepc;
                },
                0x1020_0073 => {
                    // SRET
                    const spp = (self.mstatus >> 8) & 1;
                    const spie = (self.mstatus >> 5) & 1;
                    self.mstatus = (self.mstatus & ~@as(u64, (1 << 1) | (1 << 8))) | (spie << 1) | (1 << 5);
                    self.priv = if (spp == 1) .supervisor else .user;
                    self.pc = self.sepc;
                },
                else => self.raiseTrap(CAUSE_ILLEGAL_INSN, insn),
            }
            return;
        }

        // Zicsr instructions
        const csr = (insn >> 20) & 0xFFF;
        const old = self.readCsr(csr);
        const src: u64 = if ((funct3 & 4) != 0) @as(u64, rs1) else self.x[rs1];
        const do_write = (funct3 & 3) == 1 or rs1 != 0;
        const new_v: u64 = switch (funct3 & 3) {
            1 => src,
            2 => old | src,
            3 => old & ~src,
            else => old,
        };
        if (do_write) {
            self.writeCsr(csr, new_v);
        }
        self.setReg(rd, old);
        self.pc = next_pc;
    }
};
