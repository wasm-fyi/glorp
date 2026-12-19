const std = @import("std");
const pred = @import("predicates.zig");
const tet_mesh = @import("tet_mesh.zig");
const datasets = @import("datasets.zig");

// 24 MiB static Memory64 workspace reset on every benchmark() call
var workspace: [24 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantizeF64(v: f64, scale: f64) i64 {
    return @intFromFloat(@round(v * scale));
}

fn runDataset(
    fba: *std.heap.FixedBufferAllocator,
    pts: []const pred.Vec3,
    hasher: *std.hash.XxHash64,
    expect_exact_escalations: bool,
) !void {
    const alloc = fba.allocator();
    var mesh = try tet_mesh.Delaunay3D.init(alloc, pts);
    try mesh.build(alloc);
    const m = try mesh.verifyAndMeasure(hasher);

    if (m.hull_tets < m.num_points) return error.TooFewHullTets;
    if (m.hull_volume <= 0.0) return error.InvalidVolume;
    if (expect_exact_escalations and m.stats.insphere_exact == 0) return error.ExpectedExactPredicate;

    const q_vol = quantizeF64(m.hull_volume, 1e6);
    const q_re = quantizeF64(m.mean_radius_edge, 1e6);
    const q_dih = quantizeF64(m.min_dihedral_rad, 1e6);

    hasher.update(std.mem.asBytes(&m.total_tets_with_super));
    hasher.update(std.mem.asBytes(&m.hull_tets));
    hasher.update(std.mem.asBytes(&q_vol));
    hasher.update(std.mem.asBytes(&q_re));
    hasher.update(std.mem.asBytes(&q_dih));
    hasher.update(std.mem.asBytes(&m.stats.orient3d_exact));
    hasher.update(std.mem.asBytes(&m.stats.insphere_exact));
    hasher.update(std.mem.asBytes(&m.stats.sos_tiebreaks));
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&workspace);
    var hasher = std.hash.XxHash64.init(0xDE1A_3D00_2026_0005);

    // Dataset 1: 8x8x8 exact cospherical cube lattice + 64 interior points (576 pts)
    fba.reset();
    const d1 = datasets.generateCosphericalLattice(fba.allocator()) catch return 0xDEAD_1001;
    runDataset(&fba, d1, &hasher, true) catch return 0xDEAD_1002;

    // Dataset 2: Concentric Fibonacci spherical shells (650 pts)
    fba.reset();
    const d2 = datasets.generateConcentricShells(fba.allocator()) catch return 0xDEAD_2001;
    runDataset(&fba, d2, &hasher, false) catch return 0xDEAD_2002;

    // Dataset 3: Anisotropic twisted torus filament (520 pts)
    fba.reset();
    const d3 = datasets.generateAnisotropicFilament(fba.allocator()) catch return 0xDEAD_3001;
    runDataset(&fba, d3, &hasher, false) catch return 0xDEAD_3002;

    return hasher.final();
}
