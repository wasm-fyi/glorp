const board_mod = @import("board.zig");
const Board = board_mod.Board;

const PIP_WEIGHTS_W = @Vector(24, i32){
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
    13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24,
};
const PIP_WEIGHTS_B = @Vector(24, i32){
    24, 23, 22, 21, 20, 19, 18, 17, 16, 15, 14, 13,
    12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1,
};

pub fn hasContact(b: *const Board) bool {
    if (b.bar_w > 0 or b.bar_b > 0) return true;
    var max_w: i32 = -1;
    var min_b: i32 = 24;
    for (0..24) |i| {
        const idx: i32 = @intCast(i);
        if (b.pts[i] > 0) max_w = idx;
        if (b.pts[i] < 0 and idx < min_b) min_b = idx;
    }
    return max_w >= min_b;
}

/// Evaluates position from White's perspective in centi-equity (positive = good for White).
/// Uses @Vector(24, ...) SIMD128 operations and saturating float-to-int conversion.
pub fn evaluateWhite(b: *const Board) i32 {
    if (b.off_w == 15) return 10000;
    if (b.off_b == 15) return -10000;

    var w_vec: @Vector(24, i32) = @splat(0);
    var b_vec: @Vector(24, i32) = @splat(0);
    const pts_v: @Vector(24, i8) = b.pts;
    const pts_i: @Vector(24, i32) = pts_v;
    const zero: @Vector(24, i32) = @splat(0);

    w_vec = @select(i32, pts_i > zero, pts_i, zero);
    b_vec = @select(i32, pts_i < zero, -pts_i, zero);

    const pip_w = @reduce(.Add, w_vec * PIP_WEIGHTS_W) + @as(i32, b.bar_w) * 25;
    const pip_b = @reduce(.Add, b_vec * PIP_WEIGHTS_B) + @as(i32, b.bar_b) * 25;
    const pip_diff: f32 = @floatFromInt(pip_b - pip_w);

    if (!hasContact(b)) {
        // Pure race heuristic (pip lead + borne-off bonus + wastage penalty)
        var home_gaps: f32 = 0.0;
        for (0..6) |i| {
            if (b.pts[i] == 0) home_gaps += 1.0;
        }
        var opp_gaps: f32 = 0.0;
        for (18..24) |i| {
            if (b.pts[i] == 0) opp_gaps += 1.0;
        }
        const off_bonus: f32 = @as(f32, @floatFromInt(@as(i32, b.off_w) - @as(i32, b.off_b))) * 6.0;
        const raw = pip_diff * 26.0 + off_bonus + (opp_gaps - home_gaps) * 8.0;
        const clamped = @min(@max(raw, -9500.0), 9500.0);
        return @intFromFloat(clamped);
    }

    // Contact evaluation: primes, made home points, exposed blots, bar penalties
    var score: f32 = pip_diff * 14.0;

    // Bar penalties
    score += @as(f32, @floatFromInt(@as(i32, b.bar_b) - @as(i32, b.bar_w))) * 165.0;

    // Home board made points & prime chains
    var w_prime: i32 = 0;
    var w_max_prime: i32 = 0;
    var b_prime: i32 = 0;
    var b_max_prime: i32 = 0;

    for (0..24) |i| {
        const c = b.pts[i];
        if (c >= 2) {
            w_prime += 1;
            if (w_prime > w_max_prime) w_max_prime = w_prime;
            if (i < 6) {
                score += 42.0 + @as(f32, @floatFromInt(5 - @as(i32, @intCast(i)))) * 5.0;
            } else if (i < 12) {
                score += 22.0;
            } else if (i >= 18) {
                score += 30.0; // defensive anchor
            }
        } else {
            w_prime = 0;
        }

        if (c <= -2) {
            b_prime += 1;
            if (b_prime > b_max_prime) b_max_prime = b_prime;
            if (i >= 18) {
                score -= 42.0 + @as(f32, @floatFromInt(@as(i32, @intCast(i)) - 18)) * 5.0;
            } else if (i >= 12) {
                score -= 22.0;
            } else if (i < 6) {
                score -= 30.0; // black anchor
            }
        } else {
            b_prime = 0;
        }

        // Blot vulnerability check
        if (c == 1) {
            var direct_shots: i32 = if (b.bar_b > 0 and i <= 5) 1 else 0;
            var j: usize = 0;
            while (j < i) : (j += 1) {
                if (b.pts[j] < 0 and (i - j) <= 6) direct_shots += 1;
            }
            score -= 26.0 + @as(f32, @floatFromInt(direct_shots)) * 32.0;
        } else if (c == -1) {
            var direct_shots: i32 = if (b.bar_w > 0 and i >= 18) 1 else 0;
            var j: usize = i + 1;
            while (j < 24) : (j += 1) {
                if (b.pts[j] > 0 and (j - i) <= 6) direct_shots += 1;
            }
            score += 26.0 + @as(f32, @floatFromInt(direct_shots)) * 32.0;
        }
    }

    if (w_max_prime >= 3) score += @as(f32, @floatFromInt(w_max_prime * w_max_prime)) * 11.0;
    if (b_max_prime >= 3) score -= @as(f32, @floatFromInt(b_max_prime * b_max_prime)) * 11.0;

    const clamped = @min(@max(score, -9500.0), 9500.0);
    return @intFromFloat(clamped);
}

pub fn evaluateForSide(b: *const Board, side: u1) i32 {
    const w = evaluateWhite(b);
    return if (side == 0) w else -w;
}
