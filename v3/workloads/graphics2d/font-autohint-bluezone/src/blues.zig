const std = @import("std");
const types = @import("types.zig");

const GlyphOutline = types.GlyphOutline;
const LatinMetrics = types.LatinMetrics;
const BlueZone = types.BlueZone;

fn roundPix(v: f32) f32 {
    return @floor(v + 0.5);
}

fn medianSorted(vals: []f32) f32 {
    if (vals.len == 0) return 0.0;
    std.sort.pdq(f32, vals, {}, std.sort.asc(f32));
    return vals[vals.len / 2];
}

pub fn calibrateBlueZones(glyphs: []const GlyphOutline, upem: f32) LatinMetrics {
    var metrics = LatinMetrics{
        .upem = upem,
        .std_width_h = 68.0,
        .std_width_v = 78.0,
        .blues = undefined,
    };

    for (0..types.NUM_BLUES) |i| {
        metrics.blues[i] = BlueZone{
            .ref_pos = 0.0,
            .shoot_pos = 0.0,
            .ref_fit = 0.0,
            .shoot_fit = 0.0,
            .is_top = (i != 2 and i != 3),
            .active = false,
        };
    }

    var cap_flats: [8]f32 = undefined;
    var cap_rounds: [8]f32 = undefined;
    var x_flats: [8]f32 = undefined;
    var x_rounds: [8]f32 = undefined;
    var base_flats: [16]f32 = undefined;
    var base_rounds: [16]f32 = undefined;
    var asc_vals: [8]f32 = undefined;
    var desc_vals: [8]f32 = undefined;

    var n_cf: usize = 0;
    var n_cr: usize = 0;
    var n_xf: usize = 0;
    var n_xr: usize = 0;
    var n_bf: usize = 0;
    var n_br: usize = 0;
    var n_asc: usize = 0;
    var n_desc: usize = 0;

    for (glyphs) |g| {
        var ymin: f32 = 1e6;
        var ymax: f32 = -1e6;
        for (0..g.n_pts) |i| {
            if (g.pts[i].oy < ymin) ymin = g.pts[i].oy;
            if (g.pts[i].oy > ymax) ymax = g.pts[i].oy;
        }
        switch (g.codepoint) {
            'H', 'E', 'T', 'A' => {
                if (n_cf < 8) { cap_flats[n_cf] = ymax; n_cf += 1; }
                if (n_bf < 16) { base_flats[n_bf] = ymin; n_bf += 1; }
            },
            'O', 'S' => {
                if (n_cr < 8) { cap_rounds[n_cr] = ymax; n_cr += 1; }
                if (n_br < 16) { base_rounds[n_br] = ymin; n_br += 1; }
            },
            'x', 'm', 'n' => {
                if (n_xf < 8) { x_flats[n_xf] = ymax; n_xf += 1; }
                if (n_bf < 16) { base_flats[n_bf] = ymin; n_bf += 1; }
            },
            'o', 'e' => {
                if (n_xr < 8) { x_rounds[n_xr] = ymax; n_xr += 1; }
                if (n_br < 16) { base_rounds[n_br] = ymin; n_br += 1; }
            },
            'd' => {
                if (n_asc < 8) { asc_vals[n_asc] = ymax; n_asc += 1; }
                if (n_br < 16) { base_rounds[n_br] = ymin; n_br += 1; }
            },
            'p', 'g' => {
                if (n_desc < 8) { desc_vals[n_desc] = ymin; n_desc += 1; }
                if (n_xr < 8) { x_rounds[n_xr] = ymax; n_xr += 1; }
            },
            else => {},
        }
    }

    if (n_cf > 0) {
        const ref_v = medianSorted(cap_flats[0..n_cf]);
        const sh_v = if (n_cr > 0) medianSorted(cap_rounds[0..n_cr]) else ref_v;
        metrics.blues[0] = .{ .ref_pos = ref_v, .shoot_pos = sh_v, .ref_fit = 0, .shoot_fit = 0, .is_top = true, .active = true };
    }
    if (n_xf > 0) {
        const ref_v = medianSorted(x_flats[0..n_xf]);
        const sh_v = if (n_xr > 0) medianSorted(x_rounds[0..n_xr]) else ref_v;
        metrics.blues[1] = .{ .ref_pos = ref_v, .shoot_pos = sh_v, .ref_fit = 0, .shoot_fit = 0, .is_top = true, .active = true };
    }
    if (n_bf > 0) {
        const ref_v = medianSorted(base_flats[0..n_bf]);
        const sh_v = if (n_br > 0) medianSorted(base_rounds[0..n_br]) else ref_v;
        metrics.blues[2] = .{ .ref_pos = ref_v, .shoot_pos = sh_v, .ref_fit = 0, .shoot_fit = 0, .is_top = false, .active = true };
    }
    if (n_desc > 0) {
        const ref_v = medianSorted(desc_vals[0..n_desc]);
        metrics.blues[3] = .{ .ref_pos = ref_v, .shoot_pos = ref_v - 12.0, .ref_fit = 0, .shoot_fit = 0, .is_top = false, .active = true };
    }
    if (n_asc > 0) {
        const ref_v = medianSorted(asc_vals[0..n_asc]);
        metrics.blues[4] = .{ .ref_pos = ref_v, .shoot_pos = ref_v + 10.0, .ref_fit = 0, .shoot_fit = 0, .is_top = true, .active = true };
    }

    return metrics;
}

pub fn scaleBlueZones(metrics: *LatinMetrics, ppem: f32) void {
    const scale = ppem / metrics.upem;
    for (&metrics.blues) |*bz| {
        if (!bz.active) continue;
        const ref_px = bz.ref_pos * scale;
        const shoot_px = bz.shoot_pos * scale;
        bz.ref_fit = roundPix(ref_px);
        // FreeType blue-zone overshoot suppression: suppress overshoot < 0.75 px
        const delta = @abs(shoot_px - ref_px);
        if (delta < 0.75) {
            bz.shoot_fit = bz.ref_fit;
        } else {
            bz.shoot_fit = roundPix(shoot_px);
        }
    }
}
