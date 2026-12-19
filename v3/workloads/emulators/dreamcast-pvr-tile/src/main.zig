// Sega Dreamcast PowerVR2 CLX2 Tile-Based Deferred Renderer Benchmark Entry Point
const std = @import("std");
const ta = @import("ta_binner.zig");
const tsp = @import("tsp_shade.zig");
const isp = @import("isp_rast.zig");
const scene = @import("scene.zig");

const Sha256 = std.crypto.hash.sha2.Sha256;
const Wyhash = std.hash.Wyhash;

// Static 4 MiB Memory64 VRAM (Tile Display List + OLB Arena + Texture Memory)
var pvr_vram: [ta.VRAM_SIZE]u8 align(16) = @splat(0);
// Static 640x480 ARGB8888 output framebuffer (1.2 MiB in Memory64)
var framebuffer: [ta.SCREEN_W * ta.SCREEN_H]u32 align(16) = @splat(0);

pub export fn benchmark() u64 {
    // Reset static VRAM & framebuffer so repeated invocations are 100% idempotent
    @memset(&pvr_vram, 0);
    @memset(&framebuffer, 0);

    // 1. Initialize procedural textures in VRAM & TA binner
    tsp.initTextures(&pvr_vram);
    var ta_state = ta.TaState.init(&pvr_vram);

    // 2. Submit 3D Dreamcast scene strips to Tile Accelerator (32x32 tile-list binner)
    scene.buildDreamcastScene(&ta_state);

    // 3. Run ISP infinite-plane Z/punch-through/modifier-volume + TSP deferred pass across 300 tiles
    const stats = isp.renderAllTiles(&ta_state, &framebuffer);

    // 4. Strict runtime invariants verifying TA binning, ISP depth sort, deferred savings,
    //    punch-through alpha test, modifier-volume shadows, and sorted translucent blending
    if (ta_state.tri_count < 120 or
        ta_state.olb_allocs < 300 or
        ta_state.binned_refs < 1000 or
        stats.opaque_px < 40000 or
        stats.deferred_saved_px < 10000 or
        stats.punch_px < 500 or
        stats.mod_px < 5000 or
        stats.shadow_px < 1000 or
        stats.non_bg_px < 50000 or
        stats.trans_px < 2000 or
        stats.tiles_with_trans < 20)
    {
        @trap();
    }

    // 5. Cryptographic SHA-256 + Wyhash digest over full 640x480 framebuffer & telemetry
    var sha = Sha256.init(.{});
    sha.update(std.mem.sliceAsBytes(&framebuffer));

    var meta_buf: [80]u8 = undefined;
    std.mem.writeInt(u64, meta_buf[0..8], ta_state.tri_count, .little);
    std.mem.writeInt(u64, meta_buf[8..16], ta_state.olb_allocs, .little);
    std.mem.writeInt(u64, meta_buf[16..24], ta_state.binned_refs, .little);
    std.mem.writeInt(u64, meta_buf[24..32], stats.opaque_px, .little);
    std.mem.writeInt(u64, meta_buf[32..40], stats.deferred_saved_px, .little);
    std.mem.writeInt(u64, meta_buf[40..48], stats.punch_px, .little);
    std.mem.writeInt(u64, meta_buf[48..56], stats.mod_px, .little);
    std.mem.writeInt(u64, meta_buf[56..64], stats.shadow_px, .little);
    std.mem.writeInt(u64, meta_buf[64..72], stats.trans_px, .little);
    std.mem.writeInt(u64, meta_buf[72..80], stats.tiles_with_trans, .little);
    sha.update(&meta_buf);

    var digest: [32]u8 = undefined;
    sha.final(&digest);

    var wy = Wyhash.init(0x9E37_79B9_7F4A_7C15);
    wy.update(&digest);
    return wy.final();
}
