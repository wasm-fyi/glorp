pub const Vec16u8 = @Vector(16, u8);
pub const Vec4f32 = @Vector(4, f32);

pub const UNIFORM_BINS: usize = 59;
pub const RIU2_BINS: usize = 10;

fn countTransitions(code: u8) u8 {
    var transitions: u8 = 0;
    for (0..8) |b| {
        const cur = (code >> @as(u3, @intCast(b))) & 1;
        const nxt = (code >> @as(u3, @intCast((b + 1) & 7))) & 1;
        if (cur != nxt) transitions += 1;
    }
    return transitions;
}

fn minRotation(code: u8) u8 {
    var best = code;
    var cur = code;
    for (0..7) |_| {
        cur = (cur >> 1) | (cur << 7);
        if (cur < best) best = cur;
    }
    return best;
}

pub const UNIFORM_59_LUT: [256]u8 = blk: {
    @setEvalBranchQuota(10000);
    var lut: [256]u8 = undefined;
    var next_bin: u8 = 0;
    for (0..256) |i| {
        const c: u8 = @intCast(i);
        if (countTransitions(c) <= 2) {
            lut[i] = next_bin;
            next_bin += 1;
        } else {
            lut[i] = 58;
        }
    }
    break :blk lut;
};

pub const RI_UNIFORM_LUT: [256]u8 = blk: {
    @setEvalBranchQuota(10000);
    var lut: [256]u8 = undefined;
    for (0..256) |i| {
        const c: u8 = @intCast(i);
        const r = minRotation(c);
        if (countTransitions(r) <= 2) {
            lut[i] = @popCount(r);
        } else {
            lut[i] = 9;
        }
    }
    break :blk lut;
};

/// Compute 8-neighbor LBP codes across interior rows using 16-wide SIMD128 comparisons.
pub fn computeLbpCodesSimd(img: []const u8, codes: []u8, width: usize, height: usize) void {
    const zero: Vec16u8 = @splat(0);

    for (1..height - 1) |y| {
        const r_up = (y - 1) * width;
        const r_md = y * width;
        const r_dn = (y + 1) * width;

        var x: usize = 1;
        while (x + 16 <= width - 1) : (x += 16) {
            const c: Vec16u8 = img[r_md + x ..][0..16].*;
            var acc: Vec16u8 = zero;

            inline for (.{
                .{ r_up + x - 1, 0 },
                .{ r_up + x, 1 },
                .{ r_up + x + 1, 2 },
                .{ r_md + x + 1, 3 },
                .{ r_dn + x + 1, 4 },
                .{ r_dn + x, 5 },
                .{ r_dn + x - 1, 6 },
                .{ r_md + x - 1, 7 },
            }) |nbr| {
                const n_vec: Vec16u8 = img[nbr[0]..][0..16].*;
                const bit_vec: Vec16u8 = @splat(@as(u8, 1) << nbr[1]);
                acc |= @select(u8, n_vec >= c, bit_vec, zero);
            }

            codes[r_md + x ..][0..16].* = acc;
        }

        while (x < width - 1) : (x += 1) {
            const c = img[r_md + x];
            var code: u8 = 0;
            if (img[r_up + x - 1] >= c) code |= 1 << 0;
            if (img[r_up + x] >= c) code |= 1 << 1;
            if (img[r_up + x + 1] >= c) code |= 1 << 2;
            if (img[r_md + x + 1] >= c) code |= 1 << 3;
            if (img[r_dn + x + 1] >= c) code |= 1 << 4;
            if (img[r_dn + x] >= c) code |= 1 << 5;
            if (img[r_dn + x - 1] >= c) code |= 1 << 6;
            if (img[r_md + x - 1] >= c) code |= 1 << 7;
            codes[r_md + x] = code;
        }
    }
}

/// Accumulate 8x8 grid cell 59-bin uniform LBP histograms + 10-bin rotation-invariant histogram.
pub fn buildSpatialHistograms(
    codes: []const u8,
    width: usize,
    height: usize,
    cell_size: usize,
    cell_hists: []u32,
    riu2_hist: *[RIU2_BINS]u32,
) void {
    @memset(cell_hists, 0);
    @memset(riu2_hist, 0);

    const cells_x = width / cell_size;
    for (1..height - 1) |y| {
        const cy = y / cell_size;
        const row = y * width;
        for (1..width - 1) |x| {
            const cx = x / cell_size;
            const code = codes[row + x];
            const u_bin = UNIFORM_59_LUT[code];
            const r_bin = RI_UNIFORM_LUT[code];
            cell_hists[(cy * cells_x + cx) * UNIFORM_BINS + u_bin] += 1;
            riu2_hist[r_bin] += 1;
        }
    }
}

/// Evaluate Chi-square cascade stage score between normalized cell histograms and prototype.
pub fn chiSquareCascadeScore(
    cell_hists: []const u32,
    total_cells: usize,
    stage_bias: f32,
) i32 {
    var score: f32 = 0.0;
    const eps: f32 = 1e-6;

    for (0..total_cells) |c| {
        const base = c * UNIFORM_BINS;
        var sum: u32 = 0;
        for (0..UNIFORM_BINS) |b| sum += cell_hists[base + b];
        if (sum == 0) continue;

        const inv_sum = 1.0 / @as(f32, @floatFromInt(sum));
        var chi2: f32 = 0.0;
        for (0..UNIFORM_BINS) |b| {
            const p = @as(f32, @floatFromInt(cell_hists[base + b])) * inv_sum;
            // Synthetic smooth reference distribution across uniform vs non-uniform bin
            const q: f32 = if (b < 58) 0.015 else 0.13;
            const d = p - q;
            chi2 += (d * d) / (p + q + eps);
        }
        // Cascade weak-learner stage threshold & weight
        score += if (chi2 < 0.85) (0.85 - chi2) * (1.0 + stage_bias) else -0.25 * (chi2 - 0.85);
    }

    return @intFromFloat(score * 1024.0);
}
