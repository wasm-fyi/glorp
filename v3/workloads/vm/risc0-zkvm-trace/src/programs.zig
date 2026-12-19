const std = @import("std");
const rv = @import("rv32im.zig");
const mem_mod = @import("merkle_mem.zig");

const X0: rv.Reg = 0;
const X10: rv.Reg = 10; // a0
const X11: rv.Reg = 11; // a1
const X12: rv.Reg = 12; // a2
const X13: rv.Reg = 13; // a3
const X14: rv.Reg = 14; // a4
const X15: rv.Reg = 15; // a5
const X17: rv.Reg = 17; // a7

// Program 1: RV32IM M-extension Modular Arithmetic & Fibonacci PRNG storing across multiple memory pages
pub fn loadMathAndPagingProgram(ram: *mem_mod.PagedMemory, base: u32) void {
    var code: [64]u32 = undefined;
    var n: usize = 0;
    const emit = struct {
        fn push(arr: *[64]u32, idx: *usize, insn: u32) void {
            arr[idx.*] = insn;
            idx.* += 1;
        }
    }.push;

    // a0 = 0 (acc), a1 = 1 (f0), a2 = 1 (f1), a3 = 160 (iters), a4 = 0x4000 (dst base), a5 = 997 (mod)
    emit(&code, &n, rv.addi(X10, X0, 0));
    emit(&code, &n, rv.addi(X11, X0, 1));
    emit(&code, &n, rv.addi(X12, X0, 1));
    emit(&code, &n, rv.addi(X13, X0, 160));
    emit(&code, &n, rv.lui(X14, 0x4000));
    emit(&code, &n, rv.addi(X15, X0, 997));

    const loop_idx = n;
    // t0 (x5) = f0 * f1 + 13
    emit(&code, &n, rv.mul(5, X11, X12));
    emit(&code, &n, rv.addi(5, 5, 13));
    // t1 (x6) = mulhu(f0, f1) ^ divu(t0, a5)
    emit(&code, &n, rv.mulhu(6, X11, X12));
    emit(&code, &n, rv.divu(7, 5, X15));
    emit(&code, &n, rv.xorR(6, 6, 7));
    // t2 (x28) = remu(t0, a5)
    emit(&code, &n, rv.remu(28, 5, X15));
    emit(&code, &n, rv.add(X10, X10, 28));
    emit(&code, &n, rv.xorR(X10, X10, 6));
    // store word across strided pages (stride 64 bytes -> hits 10 pages!)
    emit(&code, &n, rv.sw(X10, X14, 0));
    emit(&code, &n, rv.addi(X14, X14, 64));
    // advance Fibonacci state
    emit(&code, &n, rv.add(29, X11, X12));
    emit(&code, &n, rv.addi(X11, X12, 0));
    emit(&code, &n, rv.addi(X12, 29, 0));
    // commit every step via ECALL (a7 = 1)
    emit(&code, &n, rv.addi(X17, X0, 1));
    emit(&code, &n, rv.ecall());
    // a3 -= 1; if a3 != 0 branch loop
    emit(&code, &n, rv.addi(X13, X13, -1));
    const branch_off: i32 = -@as(i32, @intCast((n - loop_idx) * 4));
    emit(&code, &n, rv.bne(X13, X0, branch_off));

    // halt ECALL (a7 = 0)
    emit(&code, &n, rv.addi(X17, X0, 0));
    emit(&code, &n, rv.ecall());

    ram.loadProgram(base, code[0..n]);
}

// Program 2: Guest In-Memory Bubble/Insertion Sort + Checksum Verification in RV32IM
pub fn loadSortProgram(ram: *mem_mod.PagedMemory, base: u32, data_addr: u32, len: u32) void {
    // Seed guest memory array
    var rng: u32 = 0xCAFEBABE;
    for (0..len) |i| {
        rng = rng *% 1664525 +% 1013904223;
        ram.writeU32(data_addr + @as(u32, @intCast(i * 4)), (rng >> 16) & 0x7FFF);
    }

    var code: [64]u32 = undefined;
    var n: usize = 0;
    const emit = struct {
        fn push(arr: *[64]u32, idx: *usize, insn: u32) void {
            arr[idx.*] = insn;
            idx.* += 1;
        }
    }.push;

    // a0 = data_addr, a1 = len
    emit(&code, &n, rv.lui(X10, @bitCast(data_addr & 0xFFFFF000)));
    emit(&code, &n, rv.addi(X10, X10, @intCast(data_addr & 0xFFF)));
    emit(&code, &n, rv.addi(X11, X0, @intCast(len)));
    // x5 = i = 1
    emit(&code, &n, rv.addi(5, X0, 1));

    const outer_loop = n;
    const outer_exit_patch = n;
    emit(&code, &n, 0); // placeholder bge x5, a1, outer_end
    // x6 = j = i
    emit(&code, &n, rv.addi(6, 5, 0));

    const inner_loop = n;
    const inner_exit_patch1 = n;
    emit(&code, &n, 0); // placeholder bge x0, x6, inner_end (j <= 0)
    // x7 = addr(a[j]), x28 = a[j], x29 = a[j-1]
    emit(&code, &n, rv.slli(7, 6, 2));
    emit(&code, &n, rv.add(7, X10, 7));
    emit(&code, &n, rv.lw(28, 7, 0));
    emit(&code, &n, rv.lw(29, 7, -4));
    const inner_exit_patch2 = n;
    emit(&code, &n, 0); // placeholder bge x28, x29, inner_end (a[j] >= a[j-1])
    // swap a[j] and a[j-1]
    emit(&code, &n, rv.sw(29, 7, 0));
    emit(&code, &n, rv.sw(28, 7, -4));
    emit(&code, &n, rv.addi(6, 6, -1));
    const inner_back: i32 = -@as(i32, @intCast((n - inner_loop) * 4));
    emit(&code, &n, rv.jal(X0, inner_back));

    const inner_end = n;
    code[inner_exit_patch1] = rv.bge(X0, 6, @intCast((inner_end - inner_exit_patch1) * 4));
    code[inner_exit_patch2] = rv.bge(28, 29, @intCast((inner_end - inner_exit_patch2) * 4));

    emit(&code, &n, rv.addi(5, 5, 1));
    const outer_back: i32 = -@as(i32, @intCast((n - outer_loop) * 4));
    emit(&code, &n, rv.jal(X0, outer_back));

    const outer_end = n;
    code[outer_exit_patch] = rv.bge(5, X11, @intCast((outer_end - outer_exit_patch) * 4));

    // Commit sorted sum via ECALL
    emit(&code, &n, rv.lw(X10, X10, @intCast((len - 1) * 4)));
    emit(&code, &n, rv.addi(X17, X0, 1));
    emit(&code, &n, rv.ecall());
    emit(&code, &n, rv.addi(X17, X0, 0));
    emit(&code, &n, rv.ecall());

    ram.loadProgram(base, code[0..n]);
}
