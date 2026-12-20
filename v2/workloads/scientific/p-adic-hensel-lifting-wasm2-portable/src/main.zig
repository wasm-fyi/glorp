const std = @import("std");
const dixon = @import("dixon.zig");
const test_systems = @import("test_systems.zig");

/// Static wasm64 arena reset on every benchmark() call -> 0 leaks, 100% idempotent.
var arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn hashDixonResult(h_in: u64, res: dixon.DixonResult) u64 {
    var h = fnv64(h_in, res.prime_used);
    h = fnv64(h, res.digits_lifted);
    h = res.lcm_den.fnvHash(h);
    for (res.solution) |rat| {
        h = rat.num.fnvHash(h);
        h = rat.den.fnvHash(h);
    }
    const q_fold: i64 = @intFromFloat(@round(@as(f64, res.inv_fold) * 1024.0));
    h = fnv64(h, @bitCast(q_fold));
    return h;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var h: u64 = 0xcbf29ce484222325;

    // 1. Scaled Hilbert 8x8 (extremely ill-conditioned, exact rational solution)
    const sys1 = test_systems.buildScaledHilbert(alloc, 8, 16) catch return 0xDEAD0001;
    const res1 = dixon.solveDixonExact(alloc, sys1.a, sys1.b, sys1.n, sys1.k_digits) catch return 0xDEAD0002;
    h = hashDixonResult(h, res1);

    // 2. Integer Vandermonde 10x10
    const sys2 = test_systems.buildVandermonde(alloc, 10, 18) catch return 0xDEAD0003;
    const res2 = dixon.solveDixonExact(alloc, sys2.a, sys2.b, sys2.n, sys2.k_digits) catch return 0xDEAD0004;
    h = hashDixonResult(h, res2);

    // 3. Kirchhoff Resistor Network Laplacian 24x24
    const sys3 = test_systems.buildResistorNetwork(alloc, 24, 16) catch return 0xDEAD0005;
    const res3 = dixon.solveDixonExact(alloc, sys3.a, sys3.b, sys3.n, sys3.k_digits) catch return 0xDEAD0006;
    h = hashDixonResult(h, res3);

    // 4. Dense Diophantine Padé-Hankel 16x16 (requires >256 bits exact precision)
    const sys4 = test_systems.buildPadeHankel(alloc, 16, 20, 0x123456789ABCDEF0) catch return 0xDEAD0007;
    const res4 = dixon.solveDixonExact(alloc, sys4.a, sys4.b, sys4.n, sys4.k_digits) catch return 0xDEAD0008;
    h = hashDixonResult(h, res4);

    // 5. Dense Diophantine Padé-Hankel 20x20
    const sys5 = test_systems.buildPadeHankel(alloc, 20, 24, 0xFEDCBA9876543210) catch return 0xDEAD0009;
    const res5 = dixon.solveDixonExact(alloc, sys5.a, sys5.b, sys5.n, sys5.k_digits) catch return 0xDEAD000A;
    h = hashDixonResult(h, res5);

    return h;
}
