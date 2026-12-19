const std = @import("std");
const codec = @import("wasm_codec.zig");
const inst = @import("instrument.zig");
const probe = @import("vm_probe.zig");

var arena_storage: [1024 * 1024]u8 = undefined;

fn buildSampleModuleA(alloc: std.mem.Allocator) ![]u8 {
    // Module A: Multi-function CRC / bit-mixer + sign-ext + memory.fill
    var t_params = [_]codec.ValType{ .i32, .i32 };
    var t_res = [_]codec.ValType{.i32};
    var t_one_param = [_]codec.ValType{.i32};

    var types = [_]codec.FuncType{
        .{ .params = &t_params, .results = &t_res },
        .{ .params = &t_one_param, .results = &t_res },
    };

    // Func 0(n, seed): loops n times calling Func 1 and accumulating sign-extended bytes
    var f0_locals = [_]codec.LocalDecl{
        .{ .count = 2, .val_type = .i32 }, // local 2=acc, local 3=i
    };
    var f0_insns = [_]codec.Insn{
        // memory.fill(0x200, 0x5A, 64)
        .{ .opcode = 0x41, .imm_i32 = 0x200 },
        .{ .opcode = 0x41, .imm_i32 = 0x5A },
        .{ .opcode = 0x41, .imm_i32 = 64 },
        .{ .opcode = 0xFC, .sub_opcode = 11, .mem_idx0 = 0 },
        .{ .opcode = 0x20, .imm_u32 = 1 }, // local.get seed
        .{ .opcode = 0x21, .imm_u32 = 2 }, // local.set acc
        .{ .opcode = 0x41, .imm_i32 = 0 },
        .{ .opcode = 0x21, .imm_u32 = 3 }, // i = 0
        .{ .opcode = 0x02, .block_type = .empty }, // block
        .{ .opcode = 0x03, .block_type = .empty }, // loop
        .{ .opcode = 0x20, .imm_u32 = 3 },
        .{ .opcode = 0x20, .imm_u32 = 0 },
        .{ .opcode = 0x48 }, // i32.lt_s (i < n)
        .{ .opcode = 0x45 }, // i32.eqz
        .{ .opcode = 0x0D, .imm_u32 = 1 }, // br_if outer block
        // call func 1(acc ^ i)
        .{ .opcode = 0x20, .imm_u32 = 2 },
        .{ .opcode = 0x20, .imm_u32 = 3 },
        .{ .opcode = 0x73 }, // xor
        .{ .opcode = 0x10, .imm_u32 = 1 }, // call 1
        .{ .opcode = 0x21, .imm_u32 = 2 },
        // if (acc & 1) acc += 0x13 else acc ^= 0x55
        .{ .opcode = 0x20, .imm_u32 = 2 },
        .{ .opcode = 0x41, .imm_i32 = 1 },
        .{ .opcode = 0x71 },
        .{ .opcode = 0x04, .block_type = .empty },
        .{ .opcode = 0x20, .imm_u32 = 2 },
        .{ .opcode = 0x41, .imm_i32 = 0x13 },
        .{ .opcode = 0x6A },
        .{ .opcode = 0x21, .imm_u32 = 2 },
        .{ .opcode = 0x05 },
        .{ .opcode = 0x20, .imm_u32 = 2 },
        .{ .opcode = 0x41, .imm_i32 = 0x55 },
        .{ .opcode = 0x73 },
        .{ .opcode = 0x21, .imm_u32 = 2 },
        .{ .opcode = 0x0B },
        // i += 1
        .{ .opcode = 0x20, .imm_u32 = 3 },
        .{ .opcode = 0x41, .imm_i32 = 1 },
        .{ .opcode = 0x6A },
        .{ .opcode = 0x21, .imm_u32 = 3 },
        .{ .opcode = 0x0C, .imm_u32 = 0 }, // br loop
        .{ .opcode = 0x0B }, // end loop
        .{ .opcode = 0x0B }, // end block
        .{ .opcode = 0x20, .imm_u32 = 2 },
        .{ .opcode = 0x0B },
    };

    // Func 1(x): sign-extend & shift mixer
    var f1_insns = [_]codec.Insn{
        .{ .opcode = 0x20, .imm_u32 = 0 },
        .{ .opcode = 0xC0 }, // i32.extend8_s
        .{ .opcode = 0x41, .imm_i32 = 0x9E37 },
        .{ .opcode = 0x6C }, // mul
        .{ .opcode = 0x20, .imm_u32 = 0 },
        .{ .opcode = 0x41, .imm_i32 = 5 },
        .{ .opcode = 0x76 }, // shr_u
        .{ .opcode = 0x73 }, // xor
        .{ .opcode = 0xC1 }, // i32.extend16_s
        .{ .opcode = 0x0B },
    };

    var funcs = [_]codec.FuncBody{
        .{ .type_idx = 0, .locals = &f0_locals, .insns = &f0_insns },
        .{ .type_idx = 1, .locals = &.{}, .insns = &f1_insns },
    };
    var exports = [_]codec.ExportEntry{
        .{ .name = "run", .kind = 0, .index = 0 },
    };
    var data_segs = [_]codec.DataSeg{
        .{ .passive = false, .mem_idx = 0, .offset_i32 = 0x100, .bytes = "GLORP_COV_V2" },
    };

    return codec.encodeModule(alloc, .{
        .types = &types,
        .funcs = &funcs,
        .mem_initial_pages = 1,
        .mem_max_pages = 4,
        .exports = &exports,
        .data_segs = &data_segs,
    });
}

fn buildSampleModuleB(alloc: std.mem.Allocator) ![]u8 {
    // Module B: Multi-value block & br_table dispatcher
    var t_params = [_]codec.ValType{ .i32, .i32 };
    var t_res = [_]codec.ValType{.i32};
    var t_mv_res = [_]codec.ValType{ .i32, .i32 };

    var types = [_]codec.FuncType{
        .{ .params = &t_params, .results = &t_res },
        .{ .params = &.{}, .results = &t_mv_res },
    };

    var tbl_targets = [_]u32{ 0, 1, 2, 2 };
    var f0_insns = [_]codec.Insn{
        // Multi-value block producing (i32, i32)
        .{ .opcode = 0x02, .block_type = .{ .type_idx = 1 } },
        .{ .opcode = 0x02, .block_type = .empty },
        .{ .opcode = 0x02, .block_type = .empty },
        .{ .opcode = 0x02, .block_type = .empty },
        .{ .opcode = 0x20, .imm_u32 = 0 },
        .{ .opcode = 0x0E, .br_targets = &tbl_targets },
        .{ .opcode = 0x0B },
        // case 0:
        .{ .opcode = 0x20, .imm_u32 = 1 },
        .{ .opcode = 0x41, .imm_i32 = 11 },
        .{ .opcode = 0x6A },
        .{ .opcode = 0x20, .imm_u32 = 1 },
        .{ .opcode = 0x0C, .imm_u32 = 2 },
        .{ .opcode = 0x0B },
        // case 1:
        .{ .opcode = 0x20, .imm_u32 = 1 },
        .{ .opcode = 0x41, .imm_i32 = 37 },
        .{ .opcode = 0x6C },
        .{ .opcode = 0x41, .imm_i32 = 7 },
        .{ .opcode = 0x0C, .imm_u32 = 1 },
        .{ .opcode = 0x0B },
        // default:
        .{ .opcode = 0x20, .imm_u32 = 1 },
        .{ .opcode = 0x41, .imm_i32 = 3 },
        .{ .opcode = 0x6B },
        .{ .opcode = 0x41, .imm_i32 = 19 },
        .{ .opcode = 0x0B },
        .{ .opcode = 0x6A }, // sum multi-value pair
        .{ .opcode = 0x0B },
    };

    var funcs = [_]codec.FuncBody{
        .{ .type_idx = 0, .locals = &.{}, .insns = &f0_insns },
    };
    var exports = [_]codec.ExportEntry{
        .{ .name = "dispatch", .kind = 0, .index = 0 },
    };

    return codec.encodeModule(alloc, .{
        .types = &types,
        .funcs = &funcs,
        .mem_initial_pages = 1,
        .mem_max_pages = null,
        .exports = &exports,
        .data_segs = &.{},
    });
}

fn simdMixBytes(bytes: []const u8) u64 {
    const V4u32 = @Vector(4, u32);
    var acc: V4u32 = .{ 0x9E3779B9, 0x85EBCA6B, 0xC2B2AE35, 0x27D4EB2F };
    const mul: V4u32 = .{ 0x85EBCA77, 0xC2B2AE3D, 0x27D4EB2F, 0x165667B1 };
    var i: usize = 0;
    while (i + 16 <= bytes.len) : (i += 16) {
        const ptr: *align(1) const V4u32 = @ptrCast(bytes.ptr + i);
        acc = (acc ^ ptr.*) *% mul +% @as(V4u32, @splat(1));
    }
    var h: u64 = (@as(u64, acc[0]) << 32) ^ @as(u64, acc[1]) ^ (@as(u64, acc[2]) << 17) ^ @as(u64, acc[3]);
    while (i < bytes.len) : (i += 1) {
        h = (h ^ bytes[i]) *% 1099511628211;
    }
    return h;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_storage);
    const alloc = fba.allocator();

    const mod_a = buildSampleModuleA(alloc) catch return 0xDEAD0001;
    const mod_b = buildSampleModuleB(alloc) catch return 0xDEAD0002;

    var hasher = std.hash.XxHash64.init(0x517CC1B727220A95);

    const modules = [_][]const u8{ mod_a, mod_b };
    for (modules, 0..) |raw_mod, midx| {
        const plan = inst.instrumentModule(alloc, raw_mod) catch return 0xDEAD0010;
        const decoded = codec.decodeModule(alloc, plan.instrumented_wasm) catch return 0xDEAD0011;

        const mod_mix = simdMixBytes(plan.instrumented_wasm);
        hasher.update(std.mem.asBytes(&mod_mix));
        hasher.update(std.mem.asBytes(&plan.total_edges));

        var vm = probe.MiniVm.init(decoded);
        const init_func_idx: u32 = @intCast(decoded.funcs.len - 1);
        _ = vm.callFunc(init_func_idx, &.{}, 0) catch return 0xDEAD0012;

        if (midx == 0) {
            var k: i32 = 0;
            while (k < 6) : (k += 1) {
                const args = [_]i32{ 12 + k * 3, 0x1357 + k * 97 };
                const rv = vm.callFunc(0, &args, 0) catch return 0xDEAD0013;
                hasher.update(std.mem.asBytes(&rv));
            }
        } else {
            // Exercise all br_table cases (0, 1, 2, out-of-bounds default)
            var sel: i32 = 0;
            while (sel < 5) : (sel += 1) {
                const args = [_]i32{ sel, 100 + sel * 13 };
                const rv = vm.callFunc(0, &args, 0) catch return 0xDEAD0014;
                hasher.update(std.mem.asBytes(&rv));
            }
        }

        const summary = vm.collectProbeSummary(plan.total_edges, @intCast(midx));
        if (summary.covered_edges == 0 or summary.bitmap_popcnt != summary.covered_edges) {
            return 0xDEAD0015;
        }
        hasher.update(std.mem.asBytes(&summary.covered_edges));
        hasher.update(std.mem.asBytes(&summary.total_hits));
        hasher.update(std.mem.asBytes(&summary.bitmap_crc));
    }

    return hasher.final();
}
