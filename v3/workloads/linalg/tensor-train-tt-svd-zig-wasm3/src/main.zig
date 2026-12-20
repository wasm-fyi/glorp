const std = @import("std");
const tensor = @import("tensor.zig");
const tt = @import("tt.zig");
const simd = @import("simd_ops.zig");

var heap_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

fn hashTtPipeline(
    alloc: std.mem.Allocator,
    src: tensor.DenseTensor,
    rel_eps: f64,
    max_rank: usize,
    hasher: *std.hash.XxHash64,
) void {
    const decomp = tt.ttSvd(alloc, src, rel_eps, max_rank);
    const recon = tt.reconstructFull(alloc, decomp);
    const src_norm = src.normF();
    const recon_rel_err = simd.l2Diff(src.data, recon.data) / @max(src_norm, 1e-15);

    // Verify TT inner product <X, X> == ||X||_F^2 without unfolding
    const tt_norm_sq = tt.ttInnerProduct(alloc, decomp, decomp);
    const recon_norm_sq = simd.norm2Sq(recon.data);
    const inner_err = @abs(tt_norm_sq - recon_norm_sq) / @max(recon_norm_sq, 1e-15);

    // Verify TT linear combination + QR-SVD rounding: Z = round(1.5 * X - 0.5 * X) == X
    const z_raw = tt.ttLinearComb(alloc, 1.5, decomp, -0.5, decomp);
    const z_rnd = tt.ttRound(alloc, z_raw, rel_eps * 0.5, max_rank);
    const z_recon = tt.reconstructFull(alloc, z_rnd);
    const round_rel_err = simd.l2Diff(recon.data, z_recon.data) / @max(src_norm, 1e-15);

    // Hash TT ranks, compression ratio, accuracy metrics, and core energies
    for (0..decomp.ndim + 1) |k| {
        const r: u32 = @intCast(decomp.ranks[k]);
        hasher.update(std.mem.asBytes(&r));
    }
    for (0..z_rnd.ndim + 1) |k| {
        const r: u32 = @intCast(z_rnd.ranks[k]);
        hasher.update(std.mem.asBytes(&r));
    }
    const ratio_q: i64 = @intFromFloat(@round(decomp.compressionRatio() * 1_000_000.0));
    const recon_q: i64 = @intFromFloat(@round(recon_rel_err * 1e10));
    const inner_q: i64 = @intFromFloat(@round(inner_err * 1e12));
    const round_q: i64 = @intFromFloat(@round(round_rel_err * 1e10));
    const norm_q: i64 = @intFromFloat(@round(tt_norm_sq * 1e6));

    hasher.update(std.mem.asBytes(&ratio_q));
    hasher.update(std.mem.asBytes(&recon_q));
    hasher.update(std.mem.asBytes(&inner_q));
    hasher.update(std.mem.asBytes(&round_q));
    hasher.update(std.mem.asBytes(&norm_q));

    // Hash sign-invariant core Frobenius norms and rounded tensor reconstruction samples
    for (0..decomp.ndim) |k| {
        const core_nrm: i64 = @intFromFloat(@round(@sqrt(simd.norm2Sq(decomp.cores[k].data)) * 1e9));
        hasher.update(std.mem.asBytes(&core_nrm));
    }
    var idx: usize = 0;
    while (idx < z_recon.data.len) : (idx += 17) {
        const q: i64 = @intFromFloat(@round(z_recon.data[idx] * 1e8));
        hasher.update(std.mem.asBytes(&q));
    }
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var hasher = std.hash.XxHash64.init(0x775F_775F_2026_0005);

    // Case 1: 5D smooth multivariate function tensor [4, 5, 4, 5, 4]
    const t5 = tensor.genSmooth5D(alloc);
    hashTtPipeline(alloc, t5, 1e-4, 10, &hasher);
    fba.reset();

    // Case 2: 6D quantum-spin MPS tensor [4, 4, 4, 4, 4, 4]
    const t6 = tensor.genQuantum6D(alloc);
    hashTtPipeline(alloc, t6, 1e-3, 12, &hasher);
    fba.reset();

    return hasher.final();
}
