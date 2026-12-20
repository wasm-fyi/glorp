const std = @import("std");
const keyer = @import("keyer.zig");

var g_ws: keyer.KeyerWorkspace = .{};

fn verifyKeyerInvariants(ws: *keyer.KeyerWorkspace) bool {
    const green_params = keyer.KeyParams{
        .mode = .green_screen,
        .key_cb = 73.0,
        .key_cr = 50.0,
        .t_inner = 22.0,
        .t_outer = 54.0,
        .despill_strength = 0.85,
    };
    keyer.buildChromaLut(ws, green_params);
    keyer.synthesizeStudioFrame(ws, .green_screen, 0);
    keyer.extractAlphaMatteSimd(ws, green_params);
    keyer.morphologicalMatteClean(ws);

    // 1. Top-left corner (pure green screen) must key out to alpha == 0
    if (ws.clean_alpha[4 * keyer.WIDTH + 4] != 0) return false;

    // 2. Center of head (x=64, y=34, warm skin tone) must stay opaque alpha == 255
    if (ws.clean_alpha[34 * keyer.WIDTH + 64] != 255) return false;

    return true;
}

export fn benchmark() u64 {
    g_ws.spill_removed_sum = 0;

    if (!verifyKeyerInvariants(&g_ws)) {
        return 0xDEAD0001;
    }

    var hasher = std.hash.Fnv1a_64.init();

    const jobs = [_]keyer.KeyParams{
        .{ .mode = .green_screen, .key_cb = 73.0, .key_cr = 50.0, .t_inner = 20.0, .t_outer = 52.0, .despill_strength = 0.80 },
        .{ .mode = .green_screen, .key_cb = 74.0, .key_cr = 52.0, .t_inner = 24.0, .t_outer = 58.0, .despill_strength = 0.95 },
        .{ .mode = .blue_screen, .key_cb = 212.0, .key_cr = 101.0, .t_inner = 22.0, .t_outer = 55.0, .despill_strength = 0.85 },
        .{ .mode = .blue_screen, .key_cb = 208.0, .key_cr = 103.0, .t_inner = 26.0, .t_outer = 60.0, .despill_strength = 0.92 },
    };

    for (jobs, 0..) |job, idx| {
        g_ws.spill_removed_sum = 0;
        keyer.buildChromaLut(&g_ws, job);
        keyer.synthesizeStudioFrame(&g_ws, job.mode, idx);
        keyer.extractAlphaMatteSimd(&g_ws, job);
        keyer.morphologicalMatteClean(&g_ws);
        keyer.despillAndCompositeSimd(&g_ws, job);

        hasher.update(&g_ws.clean_alpha);
        hasher.update(&g_ws.out_rgba);
        const spill_bytes = std.mem.asBytes(&g_ws.spill_removed_sum);
        hasher.update(spill_bytes);
    }

    return hasher.final();
}
