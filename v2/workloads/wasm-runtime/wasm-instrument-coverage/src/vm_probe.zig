const std = @import("std");
const codec = @import("wasm_codec.zig");
const inst = @import("instrument.zig");

pub const ProbeSummary = struct {
    return_val: i32,
    covered_edges: u32,
    total_hits: u64,
    bitmap_popcnt: u32,
    bitmap_crc: u64,
};

const FrameKind = enum(u8) {
    block = 0,
    loop = 1,
    if_blk = 2,
};

const ControlFrame = struct {
    kind: FrameKind,
    start_pc: usize,
    else_pc: usize,
    end_pc: usize,
    stack_height: usize,
    arity: usize,
};

pub const MiniVm = struct {
    mod: codec.Module,
    memory: [131072]u8,

    pub fn init(mod: codec.Module) MiniVm {
        var vm = MiniVm{
            .mod = mod,
            .memory = undefined,
        };
        @memset(&vm.memory, 0);
        for (mod.data_segs) |ds| {
            if (!ds.passive and ds.offset_i32 >= 0) {
                const off: usize = @intCast(ds.offset_i32);
                if (off + ds.bytes.len <= vm.memory.len) {
                    @memcpy(vm.memory[off .. off + ds.bytes.len], ds.bytes);
                }
            }
        }
        return vm;
    }

    fn findMatchingBlocks(insns: []const codec.Insn, start: usize) struct { else_pc: usize, end_pc: usize } {
        var depth: i32 = 1;
        var else_pc: usize = 0;
        var p = start + 1;
        while (p < insns.len) : (p += 1) {
            const op = insns[p].opcode;
            if (op == 0x02 or op == 0x03 or op == 0x04) {
                depth += 1;
            } else if (op == 0x05 and depth == 1 and else_pc == 0) {
                else_pc = p;
            } else if (op == 0x0B) {
                depth -= 1;
                if (depth == 0) return .{ .else_pc = else_pc, .end_pc = p };
            }
        }
        return .{ .else_pc = else_pc, .end_pc = insns.len - 1 };
    }

    fn blockArity(self: *const MiniVm, bt: codec.BlockType) usize {
        return switch (bt) {
            .empty => 0,
            .val => 1,
            .type_idx => |ti| if (ti < self.mod.types.len) self.mod.types[ti].results.len else 1,
        };
    }

    pub fn callFunc(self: *MiniVm, func_idx: u32, args: []const i32, depth: u32) !i32 {
        if (depth > 32 or func_idx >= self.mod.funcs.len) return error.Trap;
        const f = self.mod.funcs[func_idx];
        var locals: [64]i32 = @splat(0);
        for (args, 0..) |a, i| {
            if (i < locals.len) locals[i] = a;
        }

        var vstack: [256]i32 = undefined;
        var sp: usize = 0;
        var cstack: [64]ControlFrame = undefined;
        var cp: usize = 0;

        var pc: usize = 0;
        var steps: u32 = 0;
        while (pc < f.insns.len and steps < 50000) : (steps += 1) {
            const insn = f.insns[pc];
            switch (insn.opcode) {
                0x02 => { // block
                    const m = findMatchingBlocks(f.insns, pc);
                    cstack[cp] = .{
                        .kind = .block,
                        .start_pc = pc,
                        .else_pc = m.else_pc,
                        .end_pc = m.end_pc,
                        .stack_height = sp,
                        .arity = self.blockArity(insn.block_type),
                    };
                    cp += 1;
                    pc += 1;
                },
                0x03 => { // loop
                    const m = findMatchingBlocks(f.insns, pc);
                    cstack[cp] = .{
                        .kind = .loop,
                        .start_pc = pc,
                        .else_pc = 0,
                        .end_pc = m.end_pc,
                        .stack_height = sp,
                        .arity = 0,
                    };
                    cp += 1;
                    pc += 1;
                },
                0x04 => { // if
                    sp -= 1;
                    const cond = vstack[sp];
                    const m = findMatchingBlocks(f.insns, pc);
                    if (cond != 0) {
                        cstack[cp] = .{
                            .kind = .if_blk,
                            .start_pc = pc,
                            .else_pc = m.else_pc,
                            .end_pc = m.end_pc,
                            .stack_height = sp,
                            .arity = self.blockArity(insn.block_type),
                        };
                        cp += 1;
                        pc += 1;
                    } else if (m.else_pc != 0) {
                        cstack[cp] = .{
                            .kind = .if_blk,
                            .start_pc = pc,
                            .else_pc = m.else_pc,
                            .end_pc = m.end_pc,
                            .stack_height = sp,
                            .arity = self.blockArity(insn.block_type),
                        };
                        cp += 1;
                        pc = m.else_pc + 1;
                    } else {
                        pc = m.end_pc + 1;
                    }
                },
                0x05 => { // else reached from end of then-branch
                    const frame = cstack[cp - 1];
                    cp -= 1;
                    pc = frame.end_pc + 1;
                },
                0x0B => { // end
                    if (cp == 0) break;
                    cp -= 1;
                    pc += 1;
                },
                0x0C, 0x0D => { // br / br_if
                    var take = true;
                    if (insn.opcode == 0x0D) {
                        sp -= 1;
                        take = (vstack[sp] != 0);
                    }
                    if (!take) {
                        pc += 1;
                    } else {
                        const lbl = insn.imm_u32;
                        if (lbl >= cp) break;
                        const target_idx = cp - 1 - lbl;
                        const frame = cstack[target_idx];
                        if (frame.kind == .loop) {
                            cp = target_idx + 1;
                            sp = frame.stack_height;
                            pc = frame.start_pc + 1;
                        } else {
                            // Preserve top arity values
                            if (frame.arity > 0 and sp >= frame.arity) {
                                var k: usize = 0;
                                while (k < frame.arity) : (k += 1) {
                                    vstack[frame.stack_height + k] = vstack[sp - frame.arity + k];
                                }
                                sp = frame.stack_height + frame.arity;
                            } else {
                                sp = frame.stack_height;
                            }
                            cp = target_idx;
                            pc = frame.end_pc + 1;
                        }
                    }
                },
                0x0E => { // br_table
                    sp -= 1;
                    const idx_raw = vstack[sp];
                    const tidx: usize = if (idx_raw < 0 or @as(usize, @intCast(idx_raw)) >= insn.br_targets.len - 1)
                        insn.br_targets.len - 1
                    else
                        @intCast(idx_raw);
                    const lbl = insn.br_targets[tidx];
                    if (lbl >= cp) break;
                    const target_idx = cp - 1 - lbl;
                    const frame = cstack[target_idx];
                    if (frame.kind == .loop) {
                        cp = target_idx + 1;
                        sp = frame.stack_height;
                        pc = frame.start_pc + 1;
                    } else {
                        if (frame.arity > 0 and sp >= frame.arity) {
                            var k: usize = 0;
                            while (k < frame.arity) : (k += 1) {
                                vstack[frame.stack_height + k] = vstack[sp - frame.arity + k];
                            }
                            sp = frame.stack_height + frame.arity;
                        } else {
                            sp = frame.stack_height;
                        }
                        cp = target_idx;
                        pc = frame.end_pc + 1;
                    }
                },
                0x0F => break,
                0x10 => { // call
                    const callee = insn.imm_u32;
                    const ft = self.mod.types[self.mod.funcs[callee].type_idx];
                    var call_args: [8]i32 = undefined;
                    const np = ft.params.len;
                    var i: usize = 0;
                    while (i < np) : (i += 1) {
                        call_args[np - 1 - i] = vstack[sp - 1];
                        sp -= 1;
                    }
                    const r = try self.callFunc(callee, call_args[0..np], depth + 1);
                    if (ft.results.len > 0) {
                        vstack[sp] = r;
                        sp += 1;
                    }
                    pc += 1;
                },
                0x1A => { sp -= 1; pc += 1; },
                0x20 => { vstack[sp] = locals[insn.imm_u32]; sp += 1; pc += 1; },
                0x21 => { sp -= 1; locals[insn.imm_u32] = vstack[sp]; pc += 1; },
                0x22 => { locals[insn.imm_u32] = vstack[sp - 1]; pc += 1; },
                0x28 => {
                    const addr: usize = @intCast(@as(u32, @bitCast(vstack[sp - 1])) +% insn.mem.offset);
                    vstack[sp - 1] = std.mem.readInt(i32, self.memory[addr ..][0..4], .little);
                    pc += 1;
                },
                0x2D => {
                    const addr: usize = @intCast(@as(u32, @bitCast(vstack[sp - 1])) +% insn.mem.offset);
                    vstack[sp - 1] = @as(i32, self.memory[addr]);
                    pc += 1;
                },
                0x36 => {
                    const val = vstack[sp - 1];
                    const addr: usize = @intCast(@as(u32, @bitCast(vstack[sp - 2])) +% insn.mem.offset);
                    sp -= 2;
                    std.mem.writeInt(i32, self.memory[addr ..][0..4], val, .little);
                    pc += 1;
                },
                0x3A => {
                    const val: u8 = @intCast(@as(u32, @bitCast(vstack[sp - 1])) & 0xFF);
                    const addr: usize = @intCast(@as(u32, @bitCast(vstack[sp - 2])) +% insn.mem.offset);
                    sp -= 2;
                    self.memory[addr] = val;
                    pc += 1;
                },
                0x41 => { vstack[sp] = insn.imm_i32; sp += 1; pc += 1; },
                0x45 => { vstack[sp - 1] = if (vstack[sp - 1] == 0) 1 else 0; pc += 1; },
                0x46 => { vstack[sp - 2] = if (vstack[sp - 2] == vstack[sp - 1]) 1 else 0; sp -= 1; pc += 1; },
                0x48 => { vstack[sp - 2] = if (vstack[sp - 2] < vstack[sp - 1]) 1 else 0; sp -= 1; pc += 1; },
                0x4A => { vstack[sp - 2] = if (vstack[sp - 2] > vstack[sp - 1]) 1 else 0; sp -= 1; pc += 1; },
                0x6A => { vstack[sp - 2] = vstack[sp - 2] +% vstack[sp - 1]; sp -= 1; pc += 1; },
                0x6B => { vstack[sp - 2] = vstack[sp - 2] -% vstack[sp - 1]; sp -= 1; pc += 1; },
                0x6C => { vstack[sp - 2] = vstack[sp - 2] *% vstack[sp - 1]; sp -= 1; pc += 1; },
                0x71 => { vstack[sp - 2] = vstack[sp - 2] & vstack[sp - 1]; sp -= 1; pc += 1; },
                0x72 => { vstack[sp - 2] = vstack[sp - 2] | vstack[sp - 1]; sp -= 1; pc += 1; },
                0x73 => { vstack[sp - 2] = vstack[sp - 2] ^ vstack[sp - 1]; sp -= 1; pc += 1; },
                0x74 => {
                    const sh: u5 = @truncate(@as(u32, @bitCast(vstack[sp - 1])));
                    vstack[sp - 2] = vstack[sp - 2] << sh;
                    sp -= 1;
                    pc += 1;
                },
                0x76 => {
                    const sh: u5 = @truncate(@as(u32, @bitCast(vstack[sp - 1])));
                    vstack[sp - 2] = @bitCast(@as(u32, @bitCast(vstack[sp - 2])) >> sh);
                    sp -= 1;
                    pc += 1;
                },
                0xC0 => { // i32.extend8_s
                    const b: i8 = @truncate(vstack[sp - 1]);
                    vstack[sp - 1] = @as(i32, b);
                    pc += 1;
                },
                0xC1 => { // i32.extend16_s
                    const h: i16 = @truncate(vstack[sp - 1]);
                    vstack[sp - 1] = @as(i32, h);
                    pc += 1;
                },
                0xFC => {
                    if (insn.sub_opcode == 11) { // memory.fill
                        const n: usize = @intCast(@as(u32, @bitCast(vstack[sp - 1])));
                        const v: u8 = @intCast(@as(u32, @bitCast(vstack[sp - 2])) & 0xFF);
                        const d: usize = @intCast(@as(u32, @bitCast(vstack[sp - 3])));
                        sp -= 3;
                        if (d + n <= self.memory.len) @memset(self.memory[d .. d + n], v);
                    } else if (insn.sub_opcode == 10) { // memory.copy
                        const n: usize = @intCast(@as(u32, @bitCast(vstack[sp - 1])));
                        const s: usize = @intCast(@as(u32, @bitCast(vstack[sp - 2])));
                        const d: usize = @intCast(@as(u32, @bitCast(vstack[sp - 3])));
                        sp -= 3;
                        if (d + n <= self.memory.len and s + n <= self.memory.len) {
                            std.mem.copyForwards(u8, self.memory[d .. d + n], self.memory[s .. s + n]);
                        }
                    }
                    pc += 1;
                },
                else => { pc += 1; },
            }
        }
        return if (sp > 0) vstack[sp - 1] else 0;
    }

    pub fn collectProbeSummary(self: *const MiniVm, total_edges: u32, ret_val: i32) ProbeSummary {
        var covered: u32 = 0;
        var hits: u64 = 0;
        var eid: u32 = 0;
        while (eid < total_edges) : (eid += 1) {
            const addr: usize = @intCast(inst.COUNTER_BASE + @as(i32, @intCast(eid * 4)));
            const c = std.mem.readInt(u32, self.memory[addr ..][0..4], .little);
            hits += c;
            if (c > 0) covered += 1;
        }
        const bmp_len: usize = @intCast((total_edges + 7) >> 3);
        const bmp_base: usize = @intCast(inst.BITMAP_BASE);
        var popcnt: u32 = 0;
        for (self.memory[bmp_base .. bmp_base + bmp_len]) |b| {
            popcnt += @popCount(b);
        }
        const crc = std.hash.XxHash64.hash(0xCAFEBABE12345678, self.memory[bmp_base .. bmp_base + bmp_len]);
        return .{
            .return_val = ret_val,
            .covered_edges = covered,
            .total_hits = hits,
            .bitmap_popcnt = popcnt,
            .bitmap_crc = crc,
        };
    }
};
