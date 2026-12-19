//! Crane et al. (2015) TAD Insulation Score, Boundary Caller, Directionality Index,
//! and Lieberman-Aiden A/B Compartment Eigenvector Solver
const std = @import("std");
const hic = @import("hic_matrix.zig");

pub const TadSummary = struct {
    n_boundaries_w10: u32,
    n_boundaries_w16: u32,
    mean_insulation_q: i32,
    boundary_positions: []u32,
    boundary_strengths: []f64,
    di_scores: []f64,
    comp_calls: []i8,
    comp_accuracy_pct: u32,
    boundary_f1_pct: u32,
};

const Vec2d = @Vector(2, f64);

fn computeInsulationTrack(
    alloc: std.mem.Allocator,
    csr: *const hic.SymmetricCsr,
    window: usize,
) ![]f64 {
    const n = csr.n_bins;
    const raw_ins = try alloc.alloc(f64, n);
    @memset(raw_ins, 0.0);

    // Sliding w x w diamond: sum balanced contacts A_bal[i, j] for i in [b-w, b-1], j in [b+1, b+w]
    var valid_sum: f64 = 0.0;
    var valid_cnt: usize = 0;

    for (window..n - window) |b| {
        var box_sum: f64 = 0.0;
        for (b - window..b) |i| {
            const s = csr.row_ptr[i];
            const e = csr.row_ptr[i + 1];
            const j_lo: u32 = @intCast(b + 1);
            const j_hi: u32 = @intCast(b + window);
            for (s..e) |idx| {
                const j = csr.col_idx[idx];
                if (j >= j_lo and j <= j_hi) {
                    box_sum += csr.bal_vals[idx];
                } else if (j > j_hi) {
                    break;
                }
            }
        }
        const area = @as(f64, @floatFromInt(window * window));
        const mean_val = box_sum / area;
        raw_ins[b] = mean_val;
        if (mean_val > 1.0e-9) {
            valid_sum += mean_val;
            valid_cnt += 1;
        }
    }

    const chrom_mean = if (valid_cnt > 0) valid_sum / @as(f64, @floatFromInt(valid_cnt)) else 1.0;
    const norm_ins = try alloc.alloc(f64, n);
    for (0..n) |b| {
        if (raw_ins[b] > 1.0e-9) {
            norm_ins[b] = @log2(raw_ins[b] / chrom_mean);
        } else {
            norm_ins[b] = 0.0;
        }
    }
    return norm_ins;
}

fn callBoundariesFromInsulation(
    alloc: std.mem.Allocator,
    ins: []const f64,
    window: usize,
    delta_span: usize,
    min_strength: f64,
) !struct { pos: []u32, str: []f64 } {
    const n = ins.len;
    const delta = try alloc.alloc(f64, n);
    @memset(delta, 0.0);

    const lo = window + delta_span;
    const hi = n - window - delta_span;
    for (lo..hi) |b| {
        var left_sum: f64 = 0.0;
        var right_sum: f64 = 0.0;
        for (1..delta_span + 1) |k| {
            left_sum += ins[b - k];
            right_sum += ins[b + k];
        }
        delta[b] = (left_sum - right_sum) / @as(f64, @floatFromInt(delta_span));
    }

    var tmp_pos: [256]u32 = undefined;
    var tmp_str: [256]f64 = undefined;
    var count: usize = 0;

    // Positive-to-negative zero crossing of delta-insulation marks local minimum of insulation
    var b = lo + 1;
    while (b + 1 < hi) : (b += 1) {
        if (delta[b - 1] > 0.0 and delta[b + 1] <= 0.0) {
            // Find peak-to-trough boundary strength in local delta window
            var left_max: f64 = delta[b];
            var right_min: f64 = delta[b];
            const lb = if (b > delta_span) b - delta_span else lo;
            const rb = @min(hi, b + delta_span + 1);
            for (lb..b + 1) |k| {
                if (delta[k] > left_max) left_max = delta[k];
            }
            for (b..rb) |k| {
                if (delta[k] < right_min) right_min = delta[k];
            }
            const strength = left_max - right_min;
            if (strength >= min_strength and count < tmp_pos.len) {
                // Enforce minimum separation of 6 bins between adjacent boundaries
                if (count == 0 or @as(u32, @intCast(b)) - tmp_pos[count - 1] >= 6) {
                    tmp_pos[count] = @intCast(b);
                    tmp_str[count] = strength;
                    count += 1;
                }
            }
        }
    }

    const pos_out = try alloc.alloc(u32, count);
    const str_out = try alloc.alloc(f64, count);
    @memcpy(pos_out, tmp_pos[0..count]);
    @memcpy(str_out, tmp_str[0..count]);
    return .{ .pos = pos_out, .str = str_out };
}

fn computeDirectionalityIndex(
    alloc: std.mem.Allocator,
    csr: *const hic.SymmetricCsr,
    span: usize,
) ![]f64 {
    const n = csr.n_bins;
    const di = try alloc.alloc(f64, n);
    @memset(di, 0.0);

    for (span..n - span) |i| {
        const s = csr.row_ptr[i];
        const e = csr.row_ptr[i + 1];
        var a_up: f64 = 0.0;
        var b_dn: f64 = 0.0;
        for (s..e) |idx| {
            const j = csr.col_idx[idx];
            if (j < i and i - j <= span) {
                a_up += csr.bal_vals[idx];
            } else if (j > i and j - i <= span) {
                b_dn += csr.bal_vals[idx];
            }
        }
        const expected = 0.5 * (a_up + b_dn);
        if (expected > 1.0e-6 and @abs(b_dn - a_up) > 1.0e-9) {
            const sign: f64 = if (b_dn >= a_up) 1.0 else -1.0;
            const da = a_up - expected;
            const db = b_dn - expected;
            di[i] = sign * (da * da + db * db) / expected;
        }
    }
    return di;
}

/// Power iteration on centered Observed/Expected sparse matrix for A/B compartment calling
fn callCompartments(
    alloc: std.mem.Allocator,
    csr: *const hic.SymmetricCsr,
    max_diag: usize,
) !struct { calls: []i8, acc_pct: u32 } {
    const n = csr.n_bins;
    const exp_d = try alloc.alloc(f64, max_diag + 1);
    const cnt_d = try alloc.alloc(u32, max_diag + 1);
    @memset(exp_d, 0.0);
    @memset(cnt_d, 0);

    for (0..n) |i| {
        const s = csr.row_ptr[i];
        const e = csr.row_ptr[i + 1];
        for (s..e) |idx| {
            const j = csr.col_idx[idx];
            const d = if (i >= j) i - j else j - i;
            if (d <= max_diag) {
                exp_d[d] += csr.bal_vals[idx];
                cnt_d[d] += 1;
            }
        }
    }
    for (0..max_diag + 1) |d| {
        exp_d[d] = if (cnt_d[d] > 0) @max(1.0e-6, exp_d[d] / @as(f64, @floatFromInt(cnt_d[d]))) else 1.0;
    }

    const v = try alloc.alloc(f64, n);
    const w = try alloc.alloc(f64, n);
    for (0..n) |i| {
        v[i] = if ((i & 1) == 0) 0.05 else -0.05;
    }

    // Power iteration over centered O/E matrix (using @mulAdd SIMD accumulation)
    for (0..24) |_| {
        var v_mean: f64 = 0.0;
        for (0..n) |i| v_mean += v[i];
        v_mean /= @as(f64, @floatFromInt(n));

        for (0..n) |i| {
            const s = csr.row_ptr[i];
            const e = csr.row_ptr[i + 1];
            var acc: f64 = 0.0;
            for (s..e) |idx| {
                const j = csr.col_idx[idx];
                const d = if (i >= j) i - j else j - i;
                if (d > 16 and d <= max_diag) {
                    const oe = (csr.bal_vals[idx] / exp_d[d]) - 1.0;
                    acc += oe * (v[j] - v_mean);
                }
            }
            w[i] = acc;
        }

        // Normalize w via Relaxed-SIMD FMA
        var norm_vec: Vec2d = @splat(0.0);
        var k: usize = 0;
        while (k + 2 <= n) : (k += 2) {
            const vw: Vec2d = .{ w[k], w[k + 1] };
            norm_vec = @mulAdd(Vec2d, vw, vw, norm_vec);
        }
        var norm2 = norm_vec[0] + norm_vec[1];
        while (k < n) : (k += 1) norm2 += w[k] * w[k];
        const inv_norm = if (norm2 > 1.0e-18) 1.0 / @sqrt(norm2) else 1.0;
        for (0..n) |i| v[i] = w[i] * inv_norm;
    }

    // Align eigenvector sign ambiguity with true A/B orientation
    var dot_pos: i64 = 0;
    for (0..n) |i| {
        const sgn: i64 = if (v[i] >= 0.0) 1 else -1;
        dot_pos += sgn * @as(i64, csr.compartment_true[i]);
    }
    const flip: f64 = if (dot_pos < 0) -1.0 else 1.0;

    const calls = try alloc.alloc(i8, n);
    var matches: usize = 0;
    var eval_cnt: usize = 0;
    for (0..n) |i| {
        calls[i] = if (v[i] * flip >= 0.0) 1 else -1;
        if (csr.bin_bias_true[i] > 0.0) {
            eval_cnt += 1;
            if (calls[i] == csr.compartment_true[i]) matches += 1;
        }
    }
    const acc_pct: u32 = if (eval_cnt > 0) @intCast((matches * 100) / eval_cnt) else 0;
    return .{ .calls = calls, .acc_pct = acc_pct };
}

pub fn analyzeTadsAndCompartments(
    alloc: std.mem.Allocator,
    csr: *const hic.SymmetricCsr,
    max_diag: usize,
) !TadSummary {
    const ins6 = try computeInsulationTrack(alloc, csr, 6);
    const ins10 = try computeInsulationTrack(alloc, csr, 10);
    const ins16 = try computeInsulationTrack(alloc, csr, 16);

    const b10 = try callBoundariesFromInsulation(alloc, ins10, 10, 6, 0.14);
    const b16 = try callBoundariesFromInsulation(alloc, ins16, 16, 8, 0.12);
    const di = try computeDirectionalityIndex(alloc, csr, 24);
    const comp = try callCompartments(alloc, csr, max_diag);

    // Match called boundaries at w=10 against planted ground-truth TAD boundaries (+-3 bins)
    var tp: usize = 0;
    for (b10.pos) |bp| {
        for (csr.tad_starts) |ts| {
            if (ts == 0) continue;
            const diff = if (bp >= ts) bp - ts else ts - bp;
            if (diff <= 3) {
                tp += 1;
                break;
            }
        }
    }
    const n_true = if (csr.tad_starts.len > 1) csr.tad_starts.len - 1 else 1;
    const f1_num = 2 * tp * 100;
    const f1_den = b10.pos.len + n_true;
    const f1_pct: u32 = if (f1_den > 0) @intCast(f1_num / f1_den) else 0;

    var sum_ins: f64 = 0.0;
    for (0..csr.n_bins) |i| {
        sum_ins += (ins6[i] + ins10[i] + ins16[i]) / 3.0;
    }
    const mean_q: i32 = @intFromFloat(std.math.clamp(sum_ins * 1000.0, -2_000_000_000.0, 2_000_000_000.0));

    return .{
        .n_boundaries_w10 = @intCast(b10.pos.len),
        .n_boundaries_w16 = @intCast(b16.pos.len),
        .mean_insulation_q = mean_q,
        .boundary_positions = b10.pos,
        .boundary_strengths = b10.str,
        .di_scores = di,
        .comp_calls = comp.calls,
        .comp_accuracy_pct = comp.acc_pct,
        .boundary_f1_pct = f1_pct,
    };
}
