const m = @import("mesh.zig");
const bvh_mod = @import("bvh.zig");
const baker_mod = @import("baker.zig");

var g_mesh: m.SceneMesh = undefined;
var g_bvh: bvh_mod.BVH = undefined;
var g_lm: baker_mod.Lightmap = undefined;

inline fn fnv1a64U64(h_in: u64, v: u64) u64 {
    var h = h_in;
    var s: u6 = 0;
    while (true) {
        h ^= (v >> s) & 0xff;
        h *%= 1099511628211;
        if (s == 56) break;
        s += 8;
    }
    return h;
}

export fn benchmark() u64 {
    g_mesh.buildCourtyardScene();
    g_bvh.build(&g_mesh);
    g_lm.clear();
    g_lm.rasterizeUVCharts(&g_mesh);

    if (g_lm.valid_count < 1200) return 0xDEAD0001;

    g_lm.bakeAO(&g_mesh, &g_bvh);
    g_lm.smoothAndDilate();

    // Verify physically realistic occlusion distribution: some texels heavily occluded, some bright
    var min_ao: f32 = 1.0;
    var max_ao: f32 = 0.0;
    for (0..baker_mod.LM_TEXELS) |i| {
        if (g_lm.valid[i] == 0) continue;
        const ao = g_lm.ao_filtered[i];
        if (ao < min_ao) min_ao = ao;
        if (ao > max_ao) max_ao = ao;
    }
    if (min_ao > 0.45 or max_ao < 0.85 or g_lm.total_hits == 0) {
        return 0xDEAD0002;
    }

    var checksum: u64 = 14695981039346656037;
    checksum = fnv1a64U64(checksum, g_lm.valid_count);
    checksum = fnv1a64U64(checksum, g_lm.total_rays);
    checksum = fnv1a64U64(checksum, g_lm.total_hits);

    for (0..baker_mod.LM_TEXELS) |i| {
        const q: u64 = @intFromFloat(@round(g_lm.ao_filtered[i] * 65535.0));
        checksum = fnv1a64U64(checksum, q | (@as(u64, g_lm.valid[i]) << 16));
    }

    return checksum;
}
