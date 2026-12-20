const scene = @import("hdr_scene.zig");
const bloom = @import("bloom_flare.zig");
const tonemap = @import("tonemap.zig");

var g_hdr: [scene.PIXELS]scene.Vec4 = undefined;
var g_chain: bloom.MipChain = undefined;
var g_rgba: [scene.PIXELS * 4]u8 = undefined;

inline fn mix64(x_in: u64) u64 {
    var x = x_in +% 0x9e3779b97f4a7c15;
    x = (x ^ (x >> 30)) *% 0xbf58476d1ce4e5b9;
    x = (x ^ (x >> 27)) *% 0x94d049bb133111eb;
    return x ^ (x >> 31);
}

fn verifyPipelineInvariants() u64 {
    // Verify ACES RRT+ODT curve monotonicity across [0.01 .. 32.0]
    var prev: f32 = -1.0;
    var val: f32 = 0.01;
    for (0..12) |_| {
        const tm = tonemap.acesRrtOdtFit(scene.Vec4{ val, val, val, 1.0 });
        if (tm[0] <= prev or tm[0] > 1.0) return 0xDEAD0001;
        prev = tm[0];
        val *= 2.0;
    }
    return 0;
}

export fn benchmark() u64 {
    const err = verifyPipelineInvariants();
    if (err != 0) return err;

    scene.synthesizeHdrScene(&g_hdr);
    const exposure = tonemap.computeAutoExposure(&g_hdr);
    const bloom_energy = bloom.buildBloomAndFlare(&g_hdr, &g_chain);
    if (bloom_energy <= 10.0) return 0xDEAD0002;

    tonemap.compositeAndTonemap(&g_hdr, &g_chain, exposure, &g_rgba);

    var h: u64 = 0x4143455348445232; // "ACESHDR2"
    var i: usize = 0;
    while (i + 8 <= g_rgba.len) : (i += 8) {
        const word: u64 = @as(u64, g_rgba[i + 0]) |
            (@as(u64, g_rgba[i + 1]) << 8) |
            (@as(u64, g_rgba[i + 2]) << 16) |
            (@as(u64, g_rgba[i + 3]) << 24) |
            (@as(u64, g_rgba[i + 4]) << 32) |
            (@as(u64, g_rgba[i + 5]) << 40) |
            (@as(u64, g_rgba[i + 6]) << 48) |
            (@as(u64, g_rgba[i + 7]) << 56);
        h = mix64(h ^ word);
    }
    h = mix64(h ^ @as(u64, @intFromFloat(exposure * 100000.0)));
    h = mix64(h ^ @as(u64, @intFromFloat(bloom_energy * 100.0)));
    return h;
}
