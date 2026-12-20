const std = @import("std");
const mat = @import("matrix.zig");
const lu_mod = @import("rook_lu.zig");

const N: usize = 48;
var arena_buf: [512 * 1024]u8 align(16) = undefined;

fn runCase(
    allocator: std.mem.Allocator,
    a: mat.DenseMatrix,
    rng: *mat.SplitMix64,
    factor: *lu_mod.RookLuFactor,
    x_true: []f64,
    b: []f64,
    x_sol: []f64,
    ax: []f64,
    res: []f64,
    dx: []f64,
    work: []f64,
    pivot_tol: f64,
    max_hops: u32,
    acc: u64,
) u64 {
    _ = allocator;
    var i: usize = 0;
    while (i < N) : (i += 1) {
        x_true[i] = rng.nextSigned();
    }
    a.matVec(x_true, b);

    factor.factorize(a, pivot_tol, max_hops);
    const rel_solve_res = factor.solveWithRefinement(a, b, x_sol, ax, res, dx, work);

    var h = acc;
    h = mat.mix64(h, factor.stats.rook_hops);
    h = mat.mix64(h, factor.stats.rank);
    h = mat.quantizeHash(h, factor.stats.growth_factor, 1.0e6);
    h = mat.quantizeHash(h, factor.stats.min_pivot, 1.0e9);
    h = mat.quantizeHash(h, factor.stats.max_pivot, 1.0e6);
    h = mat.quantizeHash(h, factor.stats.fact_residual, 1.0e12);
    h = mat.quantizeHash(h, rel_solve_res, 1.0e12);

    i = 0;
    while (i < N) : (i += 4) {
        h = mat.mix64(h, factor.row_perm[i]);
        h = mat.mix64(h, factor.col_perm[i]);
        h = mat.quantizeHash(h, x_sol[i], 1.0e6);
    }
    return h;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const allocator = fba.allocator();

    var a = mat.DenseMatrix.alloc(allocator, N) catch return 0xBAD00001;
    var factor = lu_mod.RookLuFactor.init(allocator, N) catch return 0xBAD00002;
    const x_true = allocator.alloc(f64, N) catch return 0xBAD00003;
    const b = allocator.alloc(f64, N) catch return 0xBAD00004;
    const x_sol = allocator.alloc(f64, N) catch return 0xBAD00005;
    const ax = allocator.alloc(f64, N) catch return 0xBAD00006;
    const res = allocator.alloc(f64, N) catch return 0xBAD00007;
    const dx = allocator.alloc(f64, N) catch return 0xBAD00008;
    const work = allocator.alloc(f64, N) catch return 0xBAD00009;

    var rng = mat.SplitMix64.init(0x524F4F4B_4C553438);
    var acc: u64 = 0xcbf29ce484222325;

    // 1. Wright-style growth matrix (partial pivoting explodes to ~2^47, rook keeps growth O(1))
    mat.buildWrightGrowthMatrix(&a, &rng);
    acc = runCase(allocator, a, &rng, &factor, x_true, b, x_sol, ax, res, dx, work, 1.0e-13, 96, acc);
    if (factor.stats.growth_factor > 10.0 or factor.stats.fact_residual > 1.0e-12) {
        return 0xDEAD0001;
    }

    // 2. Near-singular rank-(N-4) matrix with eps = 1e-7 perturbation
    mat.buildNearSingularRankDeficient(&a, &rng, 1.0e-7);
    acc = runCase(allocator, a, &rng, &factor, x_true, b, x_sol, ax, res, dx, work, 1.0e-14, 96, acc);
    if (factor.stats.fact_residual > 1.0e-11) {
        return 0xDEAD0002;
    }

    // 3. Exact rank-deficient (eps = 0.0) matrix to exercise rank truncation path
    mat.buildNearSingularRankDeficient(&a, &rng, 0.0);
    acc = runCase(allocator, a, &rng, &factor, x_true, b, x_sol, ax, res, dx, work, 1.0e-11, 96, acc);
    if (factor.stats.rank != N - 4 or factor.stats.fact_residual > 1.0e-10) {
        return 0xDEAD0003;
    }

    // 4. Graded Vandermonde-like ill-conditioned system
    mat.buildGradedVandermonde(&a, &rng);
    acc = runCase(allocator, a, &rng, &factor, x_true, b, x_sol, ax, res, dx, work, 1.0e-15, 96, acc);
    if (factor.stats.fact_residual > 1.0e-11) {
        return 0xDEAD0004;
    }

    // 5. Indefinite saddle-point KKT block system
    mat.buildSaddlePointKKT(&a, &rng);
    acc = runCase(allocator, a, &rng, &factor, x_true, b, x_sol, ax, res, dx, work, 1.0e-14, 96, acc);
    if (factor.stats.fact_residual > 1.0e-11) {
        return 0xDEAD0005;
    }

    return acc;
}
