const std = @import("std");
const simplex = @import("simplex.zig");
const erosion = @import("erosion.zig");

const GRID_W: usize = 192;
const GRID_H: usize = 192;
const CELL_COUNT: usize = GRID_W * GRID_H;

var g_heightmap: [CELL_COUNT]f32 = undefined;
var g_initial: [CELL_COUNT]f32 = undefined;
var g_flux: [CELL_COUNT]f32 = undefined;
var g_digest_words: [CELL_COUNT]i32 = undefined;

export fn benchmark() u64 {
    @memset(&g_flux, 0.0);

    const perm = simplex.PermTable.init(0x7a3d91b54c2e10f3);
    perm.generateRidgedTerrain(&g_heightmap, GRID_W, GRID_H);
    @memcpy(&g_initial, &g_heightmap);

    erosion.erodeHydraulic(&g_heightmap, &g_flux, GRID_W, GRID_H, 22000, 0x9c4e2a178d6b3f05);
    erosion.thermalWeathering(&g_heightmap, &g_initial, GRID_W, GRID_H, 3);

    // Quantize heightmap + river flux in batches of 4 with SIMD128 & sat-f2i
    const scale_h: simplex.F32x4 = @splat(100.0);
    const scale_f: simplex.F32x4 = @splat(40.0);
    var i: usize = 0;
    while (i < CELL_COUNT) : (i += 4) {
        const vh: simplex.F32x4 = g_heightmap[i..][0..4].*;
        const vf: simplex.F32x4 = g_flux[i..][0..4].*;
        const qh: simplex.I32x4 = @intFromFloat(vh * scale_h);
        const qf: simplex.I32x4 = @intFromFloat(vf * scale_f);
        const packed_v = (qh << @splat(5)) ^ qf;
        g_digest_words[i..][0..4].* = packed_v;
    }

    return std.hash.XxHash64.hash(0x20261218, std.mem.sliceAsBytes(&g_digest_words));
}
