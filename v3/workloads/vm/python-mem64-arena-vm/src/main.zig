const std = @import("std");
const arena_mod = @import("arena.zig");
const compiler_mod = @import("compiler.zig");
const vm_mod = @import("vm.zig");
const programs = @import("programs.zig");

const Arena = arena_mod.Arena;
const Compiler = compiler_mod.Compiler;
const VM = vm_mod.VM;

var global_arena: Arena = .{};
var global_vm: VM = undefined;

fn runProgram(src: []const u8) struct { result: i64, ops: u64, excs: u64, gc_runs: u64 } {
    global_arena.reset();
    global_vm.init(&global_arena);
    const code = Compiler.compileModule(&global_arena, src);
    const ops = global_vm.execute(code);
    const res = global_vm.getGlobalInt("RESULT");
    return .{
        .result = res,
        .ops = ops,
        .excs = global_vm.exceptions_caught,
        .gc_runs = global_arena.gc_runs,
    };
}

/// Exported Wasm 3.0 benchmark entry point (pure, zero imports, idempotent).
export fn benchmark() u64 {
    const suite = [_][]const u8{
        programs.PROG_INVERTED_INDEX,
        programs.PROG_DIJKSTRA_GRAPH,
        programs.PROG_OOP_AST_EVAL,
        programs.PROG_DP_SORT,
        programs.PROG_ARENA_GC_STRESS,
    };

    var hasher = std.hash.Wyhash.init(0x9e3779b97f4a7c15);
    var total_ops: u64 = 0;

    for (suite) |src| {
        const r = runProgram(src);
        const res_u: u64 = @bitCast(r.result);
        total_ops +%= r.ops;
        hasher.update(std.mem.asBytes(&res_u));
        hasher.update(std.mem.asBytes(&r.ops));
        hasher.update(std.mem.asBytes(&r.excs));
        hasher.update(std.mem.asBytes(&r.gc_runs));
    }

    hasher.update(std.mem.asBytes(&total_ops));
    return hasher.final();
}
