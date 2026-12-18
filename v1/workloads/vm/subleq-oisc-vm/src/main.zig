const std = @import("std");
const vm_mod = @import("vm.zig");
const asm_mod = @import("assembler.zig");

var g_vm: vm_mod.SubleqVM = .{};
var g_asm: asm_mod.Assembler = .{};

fn hashU64(h: u64, v: u64) u64 {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, v, .little);
    return std.hash.Fnv1a_64.hash(&buf) ^ (h *% 0x9e3779b97f4a7c15);
}

fn mixHash(h: u64, v: u64) u64 {
    var state = h ^ v;
    state *%= 1099511628211;
    state ^= state >> 31;
    return state;
}

// Program 1: Self-modifying subroutine calls for GCD(a, b) and Fibonacci(n) and Mul(x, y)
fn runSubroutineProgram(a_in: i32, b_in: i32, fib_n: i32, mul_x: i32, mul_y: i32) ?struct { gcd: i32, fib: i32, prod: i32, steps: u64 } {
    g_asm.init(&g_vm);

    const v_arg0 = g_asm.allocVar(&g_vm, 0);
    const v_arg1 = g_asm.allocVar(&g_vm, 0);
    const v_ret = g_asm.allocVar(&g_vm, 0);
    const v_gcd_res = g_asm.allocVar(&g_vm, 0);
    const v_fib_res = g_asm.allocVar(&g_vm, 0);
    const v_mul_res = g_asm.allocVar(&g_vm, 0);

    const v_f0 = g_asm.allocVar(&g_vm, 0);
    const v_f1 = g_asm.allocVar(&g_vm, 0);
    const v_ft = g_asm.allocVar(&g_vm, 0);
    const v_i = g_asm.allocVar(&g_vm, 0);

    const c_a = g_asm.allocConst(&g_vm, a_in);
    const c_b = g_asm.allocConst(&g_vm, b_in);
    const c_n = g_asm.allocConst(&g_vm, fib_n);
    const c_mx = g_asm.allocConst(&g_vm, mul_x);
    const c_my = g_asm.allocConst(&g_vm, mul_y);
    const c_zero = g_asm.allocConst(&g_vm, 0);
    const c_one = g_asm.pos_one_addr;

    const l_main = g_asm.newLabel();
    const l_gcd = g_asm.newLabel();
    const l_gcd_loop = g_asm.newLabel();
    const l_gcd_a_lt_b = g_asm.newLabel();
    const l_gcd_done_b = g_asm.newLabel();
    const l_gcd_done = g_asm.newLabel();

    const l_fib = g_asm.newLabel();
    const l_fib_loop = g_asm.newLabel();
    const l_fib_done = g_asm.newLabel();

    const l_mul = g_asm.newLabel();
    const l_mul_loop = g_asm.newLabel();
    const l_mul_done = g_asm.newLabel();

    g_asm.emitJmp(&g_vm, l_main);

    // Subroutine: GCD(v_arg0, v_arg1) -> v_ret
    g_asm.bindLabel(l_gcd);
    g_asm.bindLabel(l_gcd_loop);
    g_asm.emitJez(&g_vm, v_arg1, l_gcd_done);
    g_asm.emitJez(&g_vm, v_arg0, l_gcd_done_b);
    g_asm.emitJlt(&g_vm, v_arg0, v_arg1, l_gcd_a_lt_b);
    g_asm.emitSub(&g_vm, v_arg1, v_arg0);
    g_asm.emitJmp(&g_vm, l_gcd_loop);
    g_asm.bindLabel(l_gcd_a_lt_b);
    g_asm.emitSub(&g_vm, v_arg0, v_arg1);
    g_asm.emitJmp(&g_vm, l_gcd_loop);
    g_asm.bindLabel(l_gcd_done_b);
    g_asm.emitMov(&g_vm, v_arg1, v_arg0);
    g_asm.bindLabel(l_gcd_done);
    g_asm.emitMov(&g_vm, v_arg0, v_ret);
    const gcd_ret_slot = g_asm.emitRet(&g_vm);

    // Subroutine: FIB(v_arg0) -> v_ret
    g_asm.bindLabel(l_fib);
    g_asm.emitMov(&g_vm, c_zero, v_f0);
    g_asm.emitMov(&g_vm, c_one, v_f1);
    g_asm.emitMov(&g_vm, c_zero, v_i);
    g_asm.bindLabel(l_fib_loop);
    g_asm.emitJle(&g_vm, v_arg0, v_i, l_fib_done);
    g_asm.emitMov(&g_vm, v_f0, v_ft);
    g_asm.emitAdd(&g_vm, v_f1, v_ft);
    g_asm.emitMov(&g_vm, v_f1, v_f0);
    g_asm.emitMov(&g_vm, v_ft, v_f1);
    g_asm.emitAdd(&g_vm, c_one, v_i);
    g_asm.emitJmp(&g_vm, l_fib_loop);
    g_asm.bindLabel(l_fib_done);
    g_asm.emitMov(&g_vm, v_f0, v_ret);
    const fib_ret_slot = g_asm.emitRet(&g_vm);

    // Subroutine: MUL(v_arg0, v_arg1) -> v_ret
    g_asm.bindLabel(l_mul);
    g_asm.emitMov(&g_vm, c_zero, v_ret);
    g_asm.emitMov(&g_vm, c_zero, v_i);
    g_asm.bindLabel(l_mul_loop);
    g_asm.emitJle(&g_vm, v_arg1, v_i, l_mul_done);
    g_asm.emitAdd(&g_vm, v_arg0, v_ret);
    g_asm.emitAdd(&g_vm, c_one, v_i);
    g_asm.emitJmp(&g_vm, l_mul_loop);
    g_asm.bindLabel(l_mul_done);
    const mul_ret_slot = g_asm.emitRet(&g_vm);

    // Main: call GCD, FIB, MUL
    g_asm.bindLabel(l_main);
    g_asm.emitMov(&g_vm, c_a, v_arg0);
    g_asm.emitMov(&g_vm, c_b, v_arg1);
    g_asm.emitCall(&g_vm, l_gcd, gcd_ret_slot);
    g_asm.emitMov(&g_vm, v_ret, v_gcd_res);

    g_asm.emitMov(&g_vm, c_n, v_arg0);
    g_asm.emitCall(&g_vm, l_fib, fib_ret_slot);
    g_asm.emitMov(&g_vm, v_ret, v_fib_res);

    g_asm.emitMov(&g_vm, c_mx, v_arg0);
    g_asm.emitMov(&g_vm, c_my, v_arg1);
    g_asm.emitCall(&g_vm, l_mul, mul_ret_slot);
    g_asm.emitMov(&g_vm, v_ret, v_mul_res);

    g_asm.emitHalt(&g_vm);

    if (!g_asm.link(&g_vm)) return null;
    if (!g_vm.run(0, 2_000_000)) return null;

    return .{
        .gcd = g_vm.mem[@intCast(v_gcd_res)],
        .fib = g_vm.mem[@intCast(v_fib_res)],
        .prod = g_vm.mem[@intCast(v_mul_res)],
        .steps = g_vm.steps,
    };
}

// Program 2: Self-modifying indirect memory bubble-sort + weighted sum on an array in unified memory
fn runIndirectSortProgram(arr_in: []const i32) ?struct { base: usize, len: usize, sum: i32, steps: u64 } {
    g_asm.init(&g_vm);

    const arr_base = g_asm.allocArray(&g_vm, arr_in);
    const n_val: i32 = @intCast(arr_in.len);

    const c_base = g_asm.allocConst(&g_vm, arr_base);
    const c_end = g_asm.allocConst(&g_vm, arr_base + n_val - 1);
    const c_end_all = g_asm.allocConst(&g_vm, arr_base + n_val);
    const c_one = g_asm.pos_one_addr;
    const c_zero = g_asm.allocConst(&g_vm, 0);

    const v_i = g_asm.allocVar(&g_vm, 0);
    const v_j = g_asm.allocVar(&g_vm, 0);
    const v_j1 = g_asm.allocVar(&g_vm, 0);
    const v_a = g_asm.allocVar(&g_vm, 0);
    const v_b = g_asm.allocVar(&g_vm, 0);
    const v_sum = g_asm.allocVar(&g_vm, 0);

    const l_outer = g_asm.newLabel();
    const l_inner = g_asm.newLabel();
    const l_no_swap = g_asm.newLabel();
    const l_inner_done = g_asm.newLabel();
    const l_sort_done = g_asm.newLabel();
    const l_sum_loop = g_asm.newLabel();
    const l_sum_done = g_asm.newLabel();

    // Outer loop i = 0 .. n-1
    g_asm.emitMov(&g_vm, c_zero, v_i);
    const c_n = g_asm.allocConst(&g_vm, n_val);

    g_asm.bindLabel(l_outer);
    g_asm.emitJle(&g_vm, c_n, v_i, l_sort_done);
    g_asm.emitMov(&g_vm, c_base, v_j);

    g_asm.bindLabel(l_inner);
    g_asm.emitJle(&g_vm, c_end, v_j, l_inner_done);
    g_asm.emitMov(&g_vm, v_j, v_j1);
    g_asm.emitAdd(&g_vm, c_one, v_j1);

    g_asm.emitLoadInd(&g_vm, v_j, v_a);
    g_asm.emitLoadInd(&g_vm, v_j1, v_b);

    // If a <= b, no swap
    g_asm.emitJle(&g_vm, v_a, v_b, l_no_swap);
    g_asm.emitStoreInd(&g_vm, v_b, v_j);
    g_asm.emitStoreInd(&g_vm, v_a, v_j1);

    g_asm.bindLabel(l_no_swap);
    g_asm.emitAdd(&g_vm, c_one, v_j);
    g_asm.emitJmp(&g_vm, l_inner);

    g_asm.bindLabel(l_inner_done);
    g_asm.emitAdd(&g_vm, c_one, v_i);
    g_asm.emitJmp(&g_vm, l_outer);

    g_asm.bindLabel(l_sort_done);
    // Sum sorted elements via indirect load
    g_asm.emitMov(&g_vm, c_zero, v_sum);
    g_asm.emitMov(&g_vm, c_base, v_j);
    g_asm.bindLabel(l_sum_loop);
    g_asm.emitJle(&g_vm, c_end_all, v_j, l_sum_done);
    g_asm.emitLoadInd(&g_vm, v_j, v_a);
    g_asm.emitAdd(&g_vm, v_a, v_sum);
    g_asm.emitAdd(&g_vm, c_one, v_j);
    g_asm.emitJmp(&g_vm, l_sum_loop);

    g_asm.bindLabel(l_sum_done);
    g_asm.emitHalt(&g_vm);

    if (!g_asm.link(&g_vm)) return null;
    if (!g_vm.run(0, 5_000_000)) return null;

    return .{
        .base = @intCast(arr_base),
        .len = arr_in.len,
        .sum = g_vm.mem[@intCast(v_sum)],
        .steps = g_vm.steps,
    };
}

export fn benchmark() u64 {
    var acc: u64 = 14695981039346656037;

    // 1. Golden verification of subroutine calls
    const g1 = runSubroutineProgram(1071, 462, 14, 23, 19) orelse return 0xDEAD_0001;
    if (g1.gcd != 21 or g1.fib != 377 or g1.prod != 437) return 0xDEAD_0002;
    acc = mixHash(acc, @bitCast(@as(i64, g1.gcd)));
    acc = mixHash(acc, @bitCast(@as(i64, g1.fib)));
    acc = mixHash(acc, @bitCast(@as(i64, g1.prod)));
    acc = mixHash(acc, g1.steps);

    // 2. Multiple deterministic rounds of GCD/Fib/Mul
    const cases = [_][5]i32{
        .{ 252, 105, 16, 17, 29 },
        .{ 1029, 441, 18, 31, 41 },
        .{ 1989, 867, 20, 47, 53 },
        .{ 3570, 1428, 22, 61, 37 },
    };
    for (cases) |c| {
        const res = runSubroutineProgram(c[0], c[1], c[2], c[3], c[4]) orelse return 0xDEAD_0003;
        acc = mixHash(acc, @bitCast(@as(i64, res.gcd)));
        acc = mixHash(acc, @bitCast(@as(i64, res.fib)));
        acc = mixHash(acc, @bitCast(@as(i64, res.prod)));
        acc = mixHash(acc, res.steps);
    }

    // 3. Self-modifying indirect memory sort across 4 generated arrays
    var seed: u64 = 0x517cc1b727220a95;
    for (0..4) |_| {
        var arr: [16]i32 = undefined;
        var expected_sum: i32 = 0;
        for (&arr) |*slot| {
            seed = seed *% 6364136223846793005 +% 1442695040888963407;
            const v: i32 = @intCast((seed >> 33) % 2000);
            slot.* = v - 1000;
            expected_sum += slot.*;
        }
        const sres = runIndirectSortProgram(&arr) orelse return 0xDEAD_0004;
        if (sres.sum != expected_sum) return 0xDEAD_0005;

        // Verify sorted order in unified VM memory
        for (0..sres.len - 1) |k| {
            if (g_vm.mem[sres.base + k] > g_vm.mem[sres.base + k + 1]) return 0xDEAD_0006;
        }
        const mem_bytes = std.mem.sliceAsBytes(g_vm.mem[sres.base .. sres.base + sres.len]);
        acc = mixHash(acc, std.hash.Fnv1a_64.hash(mem_bytes));
        acc = mixHash(acc, sres.steps);
        acc = hashU64(acc, @bitCast(@as(i64, sres.sum)));
    }

    return acc;
}
