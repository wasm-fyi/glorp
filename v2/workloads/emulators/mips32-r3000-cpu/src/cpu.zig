const cop0_mod = @import("cop0.zig");
const bus_mod = @import("bus.zig");
const dec = @import("decoder.zig");

pub const Cop0 = cop0_mod.Cop0;
pub const ExcCode = cop0_mod.ExcCode;
pub const Bus = bus_mod.Bus;
pub const BusError = bus_mod.BusError;

const PipeStage = struct {
    pc: u32 = 0,
    writes_reg: u5 = 0,
    is_load: bool = false,
    valid: bool = false,
};

pub const Cpu = struct {
    gpr: [32]u32 = @splat(0),
    pc: u32 = 0x80010000,
    next_pc: u32 = 0x80010004,
    hi: u32 = 0,
    lo: u32 = 0,

    // R3000A 1-cycle Load Delay Slot latch
    load_delay_reg: u5 = 0,
    load_delay_val: u32 = 0,
    next_load_reg: u5 = 0,
    next_load_val: u32 = 0,

    // Branch Delay Slot tracking
    branch_pending: bool = false,
    in_delay_slot: bool = false,

    // 5-stage pipeline hazard/forwarding tracking (IF -> ID -> EX -> MEM -> WB)
    stage_ex: PipeStage = .{},
    stage_mem: PipeStage = .{},
    stage_wb: PipeStage = .{},
    mul_busy_until: u64 = 0,

    // Telemetry
    cycles: u64 = 0,
    instructions: u64 = 0,
    forwarding_events: u64 = 0,
    pipeline_stalls: u64 = 0,
    branch_delay_slots: u64 = 0,
    load_delay_slots: u64 = 0,

    cop0: Cop0 = .{},
    bus: Bus = .{},

    pub fn reset(self: *Cpu, entry_pc: u32) void {
        @memset(&self.gpr, 0);
        self.pc = entry_pc;
        self.next_pc = entry_pc +% 4;
        self.hi = 0;
        self.lo = 0;
        self.load_delay_reg = 0;
        self.load_delay_val = 0;
        self.next_load_reg = 0;
        self.next_load_val = 0;
        self.branch_pending = false;
        self.in_delay_slot = false;
        self.stage_ex = .{};
        self.stage_mem = .{};
        self.stage_wb = .{};
        self.mul_busy_until = 0;
        self.cycles = 0;
        self.instructions = 0;
        self.forwarding_events = 0;
        self.pipeline_stalls = 0;
        self.branch_delay_slots = 0;
        self.load_delay_slots = 0;
        self.cop0.reset();
        self.bus.reset();
    }

    inline fn flushLoadDelay(self: *Cpu) void {
        // Commit previous cycle's delayed load unless overridden by a direct write in this instruction
        if (self.load_delay_reg != 0) {
            self.gpr[self.load_delay_reg] = self.load_delay_val;
        }
        self.load_delay_reg = self.next_load_reg;
        self.load_delay_val = self.next_load_val;
        self.next_load_reg = 0;
        self.next_load_val = 0;
    }

    inline fn setRegImmediate(self: *Cpu, reg: u5, val: u32) void {
        if (reg == 0) return;
        self.gpr[reg] = val;
        // Direct write cancels any older pending delayed load to the same register
        if (self.load_delay_reg == reg) {
            self.load_delay_reg = 0;
        }
    }

    inline fn setRegDelayed(self: *Cpu, reg: u5, val: u32) void {
        if (reg == 0) return;
        self.next_load_reg = reg;
        self.next_load_val = val;
        // Consecutive load to the same register cancels the earlier pending load
        if (self.load_delay_reg == reg) {
            self.load_delay_reg = 0;
        }
        self.load_delay_slots +%= 1;
    }

    inline fn readRegForLwlLwr(self: *const Cpu, reg: u5) u32 {
        // R3000A quirk: consecutive LWL/LWR to the same rt forwards the pending load value!
        if (reg != 0 and self.load_delay_reg == reg) {
            return self.load_delay_val;
        }
        return self.gpr[reg];
    }

    fn accountPipelineHazards(self: *Cpu, d: dec.DecodedInst) void {
        // Advance 5-stage pipeline tracking: WB <- MEM <- EX
        self.stage_wb = self.stage_mem;
        self.stage_mem = self.stage_ex;

        var extra_stalls: u64 = 0;
        // Check EX/MEM -> EX forwarding or load-use observation
        if (self.stage_mem.valid and self.stage_mem.writes_reg != 0) {
            const wreg = self.stage_mem.writes_reg;
            if ((d.reads_rs and d.rs == wreg) or (d.reads_rt and d.rt == wreg)) {
                self.forwarding_events +%= 1;
            }
        }
        if (self.stage_wb.valid and self.stage_wb.writes_reg != 0) {
            const wreg = self.stage_wb.writes_reg;
            if ((d.reads_rs and d.rs == wreg) or (d.reads_rt and d.rt == wreg)) {
                self.forwarding_events +%= 1;
            }
        }

        // Multiplier/divider interlock on MFHI / MFLO / MTHI / MTLO
        if (d.kind == .mfhi or d.kind == .mflo or d.kind == .mthi or d.kind == .mtlo) {
            if (self.cycles < self.mul_busy_until) {
                extra_stalls += (self.mul_busy_until - self.cycles);
            }
        }

        self.pipeline_stalls +%= extra_stalls;
        self.cycles +%= 1 + extra_stalls;
        self.bus.tickTimer(@truncate(1 + extra_stalls));
        self.cop0.setHardwareIrq(0, self.bus.timer_irq);

        self.stage_ex = .{
            .pc = self.pc,
            .writes_reg = d.writes_reg,
            .is_load = d.is_load,
            .valid = true,
        };
    }

    fn triggerException(self: *Cpu, code: ExcCode, bad_vaddr: ?u32, cur_pc: u32, in_delay: bool, ce: u2) void {
        self.flushLoadDelay();
        const vec = self.cop0.raiseException(code, bad_vaddr, cur_pc, in_delay, ce);
        self.pc = vec;
        self.next_pc = vec +% 4;
        self.branch_pending = false;
        self.in_delay_slot = false;
    }

    pub fn step(self: *Cpu) bool {
        const cur_pc = self.pc;
        const was_delay_slot = self.branch_pending;
        self.branch_pending = false;

        // Check hardware/software interrupts before instruction fetch
        if (self.cop0.interruptsEnabled()) {
            self.triggerException(.int, null, cur_pc, was_delay_slot, 0);
            return true;
        }

        const raw = self.bus.fetch32(cur_pc) catch |err| {
            const exc: ExcCode = switch (err) {
                BusError.AddressErrorLoad => .addr_error_load,
                else => .bus_error_inst,
            };
            self.triggerException(exc, cur_pc, cur_pc, was_delay_slot, 0);
            return true;
        };

        const d = dec.decode(raw);
        self.accountPipelineHazards(d);
        self.instructions +%= 1;

        // Snapshot GPR inputs BEFORE flushing load delay slot (exact R3000A behavior)
        const rs_val = self.gpr[d.rs];
        const rt_val = self.gpr[d.rt];

        // Advance PC by default; branches will overwrite next_pc
        var next_pc_after = self.next_pc +% 4;
        self.pc = self.next_pc;

        var take_branch = false;
        var branch_target: u32 = 0;

        switch (d.kind) {
            .sll => self.setRegImmediate(d.rd, rt_val << d.shamt),
            .srl => self.setRegImmediate(d.rd, rt_val >> d.shamt),
            .sra => self.setRegImmediate(d.rd, @bitCast(@as(i32, @bitCast(rt_val)) >> d.shamt)),
            .sllv => self.setRegImmediate(d.rd, rt_val << @as(u5, @truncate(rs_val))),
            .srlv => self.setRegImmediate(d.rd, rt_val >> @as(u5, @truncate(rs_val))),
            .srav => self.setRegImmediate(d.rd, @bitCast(@as(i32, @bitCast(rt_val)) >> @as(u5, @truncate(rs_val)))),
            .jr => {
                if ((rs_val & 3) != 0) {
                    self.triggerException(.addr_error_load, rs_val, cur_pc, was_delay_slot, 0);
                    return true;
                }
                take_branch = true;
                branch_target = rs_val;
            },
            .jalr => {
                const link = cur_pc +% 8;
                if ((rs_val & 3) != 0) {
                    self.triggerException(.addr_error_load, rs_val, cur_pc, was_delay_slot, 0);
                    return true;
                }
                self.setRegImmediate(d.rd, link);
                take_branch = true;
                branch_target = rs_val;
            },
            .syscall => {
                self.triggerException(.syscall, null, cur_pc, was_delay_slot, 0);
                return true;
            },
            .break_op => {
                self.triggerException(.breakpoint, null, cur_pc, was_delay_slot, 0);
                return true;
            },
            .mfhi => self.setRegImmediate(d.rd, self.hi),
            .mthi => self.hi = rs_val,
            .mflo => self.setRegImmediate(d.rd, self.lo),
            .mtlo => self.lo = rs_val,
            .mult => {
                const prod: i64 = @as(i64, @as(i32, @bitCast(rs_val))) * @as(i64, @as(i32, @bitCast(rt_val)));
                const uprod: u64 = @bitCast(prod);
                self.lo = @truncate(uprod);
                self.hi = @truncate(uprod >> 32);
                self.mul_busy_until = self.cycles + 6;
            },
            .multu => {
                const uprod: u64 = @as(u64, rs_val) * @as(u64, rt_val);
                self.lo = @truncate(uprod);
                self.hi = @truncate(uprod >> 32);
                self.mul_busy_until = self.cycles + 6;
            },
            .div => {
                const n: i32 = @bitCast(rs_val);
                const den: i32 = @bitCast(rt_val);
                if (den == 0) {
                    self.hi = rs_val;
                    self.lo = if (n >= 0) 0xFFFFFFFF else 1;
                } else if (n == -0x80000000 and den == -1) {
                    self.lo = 0x80000000;
                    self.hi = 0;
                } else {
                    self.lo = @bitCast(@divTrunc(n, den));
                    self.hi = @bitCast(@rem(n, den));
                }
                self.mul_busy_until = self.cycles + 16;
            },
            .divu => {
                if (rt_val == 0) {
                    self.hi = rs_val;
                    self.lo = 0xFFFFFFFF;
                } else {
                    self.lo = rs_val / rt_val;
                    self.hi = rs_val % rt_val;
                }
                self.mul_busy_until = self.cycles + 16;
            },
            .add => {
                const a: i32 = @bitCast(rs_val);
                const b: i32 = @bitCast(rt_val);
                const res = @addWithOverflow(a, b);
                if (res[1] != 0) {
                    self.triggerException(.overflow, null, cur_pc, was_delay_slot, 0);
                    return true;
                }
                self.setRegImmediate(d.rd, @bitCast(res[0]));
            },
            .addu => self.setRegImmediate(d.rd, rs_val +% rt_val),
            .sub => {
                const a: i32 = @bitCast(rs_val);
                const b: i32 = @bitCast(rt_val);
                const res = @subWithOverflow(a, b);
                if (res[1] != 0) {
                    self.triggerException(.overflow, null, cur_pc, was_delay_slot, 0);
                    return true;
                }
                self.setRegImmediate(d.rd, @bitCast(res[0]));
            },
            .subu => self.setRegImmediate(d.rd, rs_val -% rt_val),
            .and_op => self.setRegImmediate(d.rd, rs_val & rt_val),
            .or_op => self.setRegImmediate(d.rd, rs_val | rt_val),
            .xor_op => self.setRegImmediate(d.rd, rs_val ^ rt_val),
            .nor_op => self.setRegImmediate(d.rd, ~(rs_val | rt_val)),
            .slt => self.setRegImmediate(d.rd, if (@as(i32, @bitCast(rs_val)) < @as(i32, @bitCast(rt_val))) 1 else 0),
            .sltu => self.setRegImmediate(d.rd, if (rs_val < rt_val) 1 else 0),
            .bltz => {
                take_branch = @as(i32, @bitCast(rs_val)) < 0;
                branch_target = self.pc +% (d.simm32 << 2);
            },
            .bgez => {
                take_branch = @as(i32, @bitCast(rs_val)) >= 0;
                branch_target = self.pc +% (d.simm32 << 2);
            },
            .bltzal => {
                self.setRegImmediate(31, cur_pc +% 8);
                take_branch = @as(i32, @bitCast(rs_val)) < 0;
                branch_target = self.pc +% (d.simm32 << 2);
            },
            .bgezal => {
                self.setRegImmediate(31, cur_pc +% 8);
                take_branch = @as(i32, @bitCast(rs_val)) >= 0;
                branch_target = self.pc +% (d.simm32 << 2);
            },
            .j => {
                take_branch = true;
                branch_target = (self.pc & 0xF0000000) | (@as(u32, d.target26) << 2);
            },
            .jal => {
                self.setRegImmediate(31, cur_pc +% 8);
                take_branch = true;
                branch_target = (self.pc & 0xF0000000) | (@as(u32, d.target26) << 2);
            },
            .beq => {
                take_branch = (rs_val == rt_val);
                branch_target = self.pc +% (d.simm32 << 2);
            },
            .bne => {
                take_branch = (rs_val != rt_val);
                branch_target = self.pc +% (d.simm32 << 2);
            },
            .blez => {
                take_branch = (@as(i32, @bitCast(rs_val)) <= 0);
                branch_target = self.pc +% (d.simm32 << 2);
            },
            .bgtz => {
                take_branch = (@as(i32, @bitCast(rs_val)) > 0);
                branch_target = self.pc +% (d.simm32 << 2);
            },
            .addi => {
                const a: i32 = @bitCast(rs_val);
                const b: i32 = @bitCast(d.simm32);
                const res = @addWithOverflow(a, b);
                if (res[1] != 0) {
                    self.triggerException(.overflow, null, cur_pc, was_delay_slot, 0);
                    return true;
                }
                self.setRegImmediate(d.rt, @bitCast(res[0]));
            },
            .addiu => self.setRegImmediate(d.rt, rs_val +% d.simm32),
            .slti => self.setRegImmediate(d.rt, if (@as(i32, @bitCast(rs_val)) < @as(i32, @bitCast(d.simm32))) 1 else 0),
            .sltiu => self.setRegImmediate(d.rt, if (rs_val < d.simm32) 1 else 0),
            .andi => self.setRegImmediate(d.rt, rs_val & d.imm16),
            .ori => self.setRegImmediate(d.rt, rs_val | d.imm16),
            .xori => self.setRegImmediate(d.rt, rs_val ^ d.imm16),
            .lui => self.setRegImmediate(d.rt, @as(u32, d.imm16) << 16),
            .mfc0 => {
                const v = self.cop0.read(d.rd);
                self.setRegDelayed(d.rt, v);
            },
            .mtc0 => self.cop0.write(d.rd, rt_val),
            .rfe => self.cop0.rfe(),
            .lb => {
                const addr = rs_val +% d.simm32;
                const b = self.bus.read8(addr) catch {
                    self.triggerException(.bus_error_data, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
                const sext: u32 = @bitCast(@as(i32, @as(i8, @bitCast(b))));
                self.setRegDelayed(d.rt, sext);
            },
            .lbu => {
                const addr = rs_val +% d.simm32;
                const b = self.bus.read8(addr) catch {
                    self.triggerException(.bus_error_data, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
                self.setRegDelayed(d.rt, b);
            },
            .lh => {
                const addr = rs_val +% d.simm32;
                const h = self.bus.read16(addr) catch |err| {
                    const exc: ExcCode = if (err == BusError.AddressErrorLoad) .addr_error_load else .bus_error_data;
                    self.triggerException(exc, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
                const sext: u32 = @bitCast(@as(i32, @as(i16, @bitCast(h))));
                self.setRegDelayed(d.rt, sext);
            },
            .lhu => {
                const addr = rs_val +% d.simm32;
                const h = self.bus.read16(addr) catch |err| {
                    const exc: ExcCode = if (err == BusError.AddressErrorLoad) .addr_error_load else .bus_error_data;
                    self.triggerException(exc, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
                self.setRegDelayed(d.rt, h);
            },
            .lw => {
                const addr = rs_val +% d.simm32;
                const w = self.bus.read32(addr) catch |err| {
                    const exc: ExcCode = if (err == BusError.AddressErrorLoad) .addr_error_load else .bus_error_data;
                    self.triggerException(exc, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
                self.setRegDelayed(d.rt, w);
            },
            .lwl => {
                const addr = rs_val +% d.simm32;
                const word = self.bus.read32AlignedRaw(addr) catch {
                    self.triggerException(.bus_error_data, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
                const cur_rt = self.readRegForLwlLwr(d.rt);
                const merged: u32 = switch (@as(u2, @truncate(addr))) {
                    0 => (cur_rt & 0x00FFFFFF) | (word << 24),
                    1 => (cur_rt & 0x0000FFFF) | (word << 16),
                    2 => (cur_rt & 0x000000FF) | (word << 8),
                    3 => word,
                };
                self.setRegDelayed(d.rt, merged);
            },
            .lwr => {
                const addr = rs_val +% d.simm32;
                const word = self.bus.read32AlignedRaw(addr) catch {
                    self.triggerException(.bus_error_data, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
                const cur_rt = self.readRegForLwlLwr(d.rt);
                const merged: u32 = switch (@as(u2, @truncate(addr))) {
                    0 => word,
                    1 => (cur_rt & 0xFF000000) | (word >> 8),
                    2 => (cur_rt & 0xFFFF0000) | (word >> 16),
                    3 => (cur_rt & 0xFFFFFF00) | (word >> 24),
                };
                self.setRegDelayed(d.rt, merged);
            },
            .sb => {
                const addr = rs_val +% d.simm32;
                self.bus.write8(addr, @truncate(rt_val), self.cop0.isolateCache()) catch {
                    self.triggerException(.bus_error_data, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
            },
            .sh => {
                const addr = rs_val +% d.simm32;
                self.bus.write16(addr, @truncate(rt_val), self.cop0.isolateCache()) catch |err| {
                    const exc: ExcCode = if (err == BusError.AddressErrorStore) .addr_error_store else .bus_error_data;
                    self.triggerException(exc, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
            },
            .sw => {
                const addr = rs_val +% d.simm32;
                self.bus.write32(addr, rt_val, self.cop0.isolateCache()) catch |err| {
                    const exc: ExcCode = if (err == BusError.AddressErrorStore) .addr_error_store else .bus_error_data;
                    self.triggerException(exc, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
            },
            .swl => {
                const addr = rs_val +% d.simm32;
                const cur_mem = self.bus.read32AlignedRaw(addr) catch {
                    self.triggerException(.bus_error_data, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
                const merged: u32 = switch (@as(u2, @truncate(addr))) {
                    0 => (cur_mem & 0xFFFFFF00) | (rt_val >> 24),
                    1 => (cur_mem & 0xFFFF0000) | (rt_val >> 16),
                    2 => (cur_mem & 0xFF000000) | (rt_val >> 8),
                    3 => rt_val,
                };
                self.bus.write32AlignedRaw(addr, merged, self.cop0.isolateCache()) catch {
                    self.triggerException(.bus_error_data, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
            },
            .swr => {
                const addr = rs_val +% d.simm32;
                const cur_mem = self.bus.read32AlignedRaw(addr) catch {
                    self.triggerException(.bus_error_data, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
                const merged: u32 = switch (@as(u2, @truncate(addr))) {
                    0 => rt_val,
                    1 => (cur_mem & 0x000000FF) | (rt_val << 8),
                    2 => (cur_mem & 0x0000FFFF) | (rt_val << 16),
                    3 => (cur_mem & 0x00FFFFFF) | (rt_val << 24),
                };
                self.bus.write32AlignedRaw(addr, merged, self.cop0.isolateCache()) catch {
                    self.triggerException(.bus_error_data, addr, cur_pc, was_delay_slot, 0);
                    return true;
                };
            },
            .cop_unusable => {
                self.triggerException(.cop_unusable, null, cur_pc, was_delay_slot, d.cop_id);
                return true;
            },
            .reserved => {
                self.triggerException(.reserved_inst, null, cur_pc, was_delay_slot, 0);
                return true;
            },
        }

        if (d.is_branch) {
            self.branch_pending = true;
            self.branch_delay_slots +%= 1;
            if (take_branch) {
                next_pc_after = branch_target;
            }
        }
        self.next_pc = next_pc_after;
        self.flushLoadDelay();
        return true;
    }

    pub fn runUntilHalt(self: *Cpu, halt_pc: u32, max_steps: u64) bool {
        var steps: u64 = 0;
        while (steps < max_steps) : (steps += 1) {
            if (self.pc == halt_pc) return true;
            _ = self.step();
        }
        return false;
    }
};
