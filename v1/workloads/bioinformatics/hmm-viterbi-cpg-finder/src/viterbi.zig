const std = @import("std");
const mod = @import("cpg_model.zig");

pub const IslandSpan = struct {
    start: u32,
    end: u32,
    gc_permille: u32,
    cpg_oe_permille: u32,
};

pub const DecodeSummary = struct {
    best_log_prob: f64,
    plus_bases: u32,
    islands: []IslandSpan,
    verified: bool,
};

pub fn decodeViterbi(
    alloc: std.mem.Allocator,
    model: *const mod.CpGModel,
    seq: []const u8,
) !DecodeSummary {
    const T = seq.len;
    const back = try alloc.alloc([mod.NUM_STATES]u8, T);
    defer alloc.free(back);

    const path = try alloc.alloc(u8, T);
    defer alloc.free(path);

    var prev_score: [mod.NUM_STATES]f64 = undefined;
    var cur_score: [mod.NUM_STATES]f64 = undefined;

    const x0 = seq[0];
    for (0..mod.NUM_STATES) |s| {
        prev_score[s] = model.log_init[s] + model.log_emit[s][x0];
        back[0][s] = 255;
    }

    for (1..T) |t| {
        const xt = seq[t];
        for (0..mod.NUM_STATES) |v| {
            var best_s: f64 = -1e100;
            var best_u: u8 = 0;
            for (0..mod.NUM_STATES) |u| {
                const cand = prev_score[u] + model.log_trans[u][v];
                if (cand > best_s) {
                    best_s = cand;
                    best_u = @intCast(u);
                }
            }
            cur_score[v] = best_s + model.log_emit[v][xt];
            back[t][v] = best_u;
        }
        prev_score = cur_score;
    }

    var best_final: f64 = -1e100;
    var cur_state: u8 = 0;
    for (0..mod.NUM_STATES) |s| {
        if (prev_score[s] > best_final) {
            best_final = prev_score[s];
            cur_state = @intCast(s);
        }
    }

    var ti: usize = T;
    while (ti > 0) {
        ti -= 1;
        path[ti] = cur_state;
        cur_state = back[ti][cur_state];
    }

    // Verify joint log-probability of decoded Viterbi path matches DP optimum
    var joint_ll: f64 = model.log_init[path[0]] + model.log_emit[path[0]][seq[0]];
    for (1..T) |t| {
        joint_ll += model.log_trans[path[t - 1]][path[t]] + model.log_emit[path[t]][seq[t]];
    }
    const verified = @abs(joint_ll - best_final) < 1e-6;

    // Segment contiguous CpG+ islands (filtering tiny < 60bp artifacts)
    var islands: std.ArrayListUnmanaged(IslandSpan) = .empty;
    var plus_bases: u32 = 0;
    var in_island = false;
    var isl_start: usize = 0;

    for (0..T + 1) |t| {
        const is_p = (t < T) and mod.isPlusState(path[t]);
        if (is_p) plus_bases += 1;

        if (is_p and !in_island) {
            in_island = true;
            isl_start = t;
        } else if (!is_p and in_island) {
            in_island = false;
            const len = t - isl_start;
            if (len >= 60) {
                var cnt_c: u32 = 0;
                var cnt_g: u32 = 0;
                var cnt_cg: u32 = 0;
                for (isl_start..t) |p| {
                    if (seq[p] == 1) cnt_c += 1;
                    if (seq[p] == 2) cnt_g += 1;
                    if (p + 1 < t and seq[p] == 1 and seq[p + 1] == 2) cnt_cg += 1;
                }
                const n_u32: u32 = @intCast(len);
                const gc_pm = ((cnt_c + cnt_g) * 1000) / n_u32;
                const denom = cnt_c * cnt_g;
                const oe_pm = if (denom > 0) (cnt_cg * n_u32 * 1000) / denom else 0;
                try islands.append(alloc, .{
                    .start = @intCast(isl_start),
                    .end = @intCast(t),
                    .gc_permille = gc_pm,
                    .cpg_oe_permille = oe_pm,
                });
            }
        }
    }

    return .{
        .best_log_prob = best_final,
        .plus_bases = plus_bases,
        .islands = try islands.toOwnedSlice(alloc),
        .verified = verified,
    };
}
