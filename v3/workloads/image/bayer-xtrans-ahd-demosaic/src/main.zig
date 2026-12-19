const std = @import("std");
const raw_mod = @import("raw.zig");
const ahd_mod = @import("ahd.zig");

const Sha256 = std.crypto.hash.sha2.Sha256;
const Wyhash = std.hash.Wyhash;

// Static 4 MiB arena reset each benchmark() call -> zero host imports, 100% idempotent
var arena_mem: [4 * 1024 * 1024]u8 align(16) = undefined;

fn runAhdPipeline(allocator: std.mem.Allocator) !u64 {
    const gt = try raw_mod.synthesizeGroundTruth(allocator);
    const bayer = try raw_mod.sampleBayerRaw(allocator, gt);

    const bilinear = try raw_mod.bilinearDemosaic(allocator, bayer);
    const ahd = try ahd_mod.demosaicAhd(allocator, bayer);

    const psnr_bilin = raw_mod.computePsnr(gt, bilinear);
    const psnr_ahd = raw_mod.computePsnr(gt, ahd.rgb);

    // Strict quality invariant: AHD must significantly outperform naive bilinear demosaicing
    if (!(psnr_ahd > psnr_bilin + 2.0) or ahd.horiz_selected == 0 or ahd.vert_selected == 0) {
        @trap();
    }

    var sha = Sha256.init(.{});
    var rgb_bytes: [3]u8 = undefined;
    for (0..raw_mod.N_PX) |i| {
        rgb_bytes[0] = @intFromFloat(raw_mod.clamp01(ahd.rgb.r[i]) * 255.0 + 0.5);
        rgb_bytes[1] = @intFromFloat(raw_mod.clamp01(ahd.rgb.g[i]) * 255.0 + 0.5);
        rgb_bytes[2] = @intFromFloat(raw_mod.clamp01(ahd.rgb.b[i]) * 255.0 + 0.5);
        sha.update(&rgb_bytes);
    }

    var meta: [16]u8 = undefined;
    std.mem.writeInt(u32, meta[0..4], ahd.horiz_selected, .little);
    std.mem.writeInt(u32, meta[4..8], ahd.vert_selected, .little);
    std.mem.writeInt(u32, meta[8..12], @intFromFloat(psnr_bilin * 1000.0 + 0.5), .little);
    std.mem.writeInt(u32, meta[12..16], @intFromFloat(psnr_ahd * 1000.0 + 0.5), .little);
    sha.update(&meta);

    var digest: [32]u8 = undefined;
    sha.final(&digest);

    var wy = Wyhash.init(0xA4D_DE30_5A1C_2026);
    wy.update(&digest);
    return wy.final();
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    return runAhdPipeline(fba.allocator()) catch @trap();
}
