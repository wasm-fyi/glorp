const std = @import("std");
const types = @import("types.zig");

const GlyphOutline = types.GlyphOutline;
const Segment = types.Segment;
const AxisEdge = types.AxisEdge;
const LatinMetrics = types.LatinMetrics;
const Dir = types.Dir;

fn roundPix(v: f32) f32 {
    return @floor(v + 0.5);
}

fn classifyDir(dx: f32, dy: f32) Dir {
    const ax = @abs(dx);
    const ay = @abs(dy);
    if (ax < 1.0 and ay < 1.0) return .none;
    if (ay <= ax * 0.25) {
        return if (dx > 0) .right else .left;
    }
    if (ax <= ay * 0.25) {
        return if (dy > 0) .up else .down;
    }
    return .none;
}

pub const AxisHints = struct {
    segs: [types.MAX_SEGS]Segment,
    n_segs: usize,
    edges: [types.MAX_EDGES]AxisEdge,
    n_edges: usize,
    is_vertical_stems: bool, // true = vertical stems (X coords), false = horizontal stems (Y coords)
};

pub fn extractSegments(g: *const GlyphOutline, is_vert: bool) AxisHints {
    var hints = AxisHints{
        .segs = undefined,
        .n_segs = 0,
        .edges = undefined,
        .n_edges = 0,
        .is_vertical_stems = is_vert,
    };

    var c_start: usize = 0;
    for (0..g.n_contours) |ci| {
        const c_end = g.contour_ends[ci];
        const c_len = c_end - c_start;
        if (c_len < 3) {
            c_start = c_end;
            continue;
        }

        var i: usize = 0;
        while (i < c_len) {
            const p0 = g.pts[c_start + i];
            const nxt = (i + 1) % c_len;
            const p1 = g.pts[c_start + nxt];
            const d = classifyDir(p1.ox - p0.ox, p1.oy - p0.oy);

            const match_axis = if (is_vert) (d == .up or d == .down) else (d == .left or d == .right);
            if (match_axis and hints.n_segs < types.MAX_SEGS) {
                var j = i + 1;
                var last_idx = nxt;
                while (j < c_len) {
                    const pa = g.pts[c_start + (j % c_len)];
                    const pb = g.pts[c_start + ((j + 1) % c_len)];
                    if (classifyDir(pb.ox - pa.ox, pb.oy - pa.oy) == d) {
                        last_idx = (j + 1) % c_len;
                        j += 1;
                    } else {
                        break;
                    }
                }
                const plast = g.pts[c_start + last_idx];
                const pos = if (is_vert) 0.5 * (p0.ox + plast.ox) else 0.5 * (p0.oy + plast.oy);
                const c0 = if (is_vert) p0.oy else p0.ox;
                const c1 = if (is_vert) plast.oy else plast.ox;
                const is_round = !p0.on_curve or !p1.on_curve or !plast.on_curve;
                hints.segs[hints.n_segs] = Segment{
                    .dir = d,
                    .pos = pos,
                    .min_coord = @min(c0, c1),
                    .max_coord = @max(c0, c1),
                    .first_pt = c_start + i,
                    .last_pt = c_start + last_idx,
                    .is_round = is_round,
                    .link_idx = -1,
                    .serif_idx = -1,
                    .edge_idx = -1,
                    .score = 1e9,
                };
                hints.n_segs += 1;
                i = j;
                continue;
            }
            i += 1;
        }
        c_start = c_end;
    }

    return hints;
}

pub fn linkSegments(hints: *AxisHints, std_width: f32) void {
    const n = hints.n_segs;
    for (0..n) |i| {
        const s1 = hints.segs[i];
        var best_j: i16 = -1;
        var best_score: f32 = 1e9;
        for (0..n) |j| {
            if (i == j) continue;
            const s2 = hints.segs[j];
            // Opposite directions form a stem
            const opp = (s1.dir == .up and s2.dir == .down) or
                (s1.dir == .down and s2.dir == .up) or
                (s1.dir == .left and s2.dir == .right) or
                (s1.dir == .right and s2.dir == .left);
            if (!opp) continue;

            const overlap = @min(s1.max_coord, s2.max_coord) - @max(s1.min_coord, s2.min_coord);
            if (overlap <= 8.0) continue;

            const dist = @abs(s2.pos - s1.pos);
            if (dist < 10.0 or dist > std_width * 3.2) continue;

            const width_diff = @abs(dist - std_width);
            const score = dist + width_diff * 1.5 - overlap * 0.25;
            if (score < best_score) {
                best_score = score;
                best_j = @intCast(j);
            }
        }
        if (best_j >= 0) {
            hints.segs[i].link_idx = best_j;
            hints.segs[i].score = best_score;
        }
    }
}

pub fn buildAndHintEdges(hints: *AxisHints, metrics: *const LatinMetrics, ppem: f32) void {
    const scale = ppem / metrics.upem;
    const threshold_fu: f32 = 0.35 / scale;

    // Group segments with nearly equal positions into AxisEdges
    for (0..hints.n_segs) |si| {
        const seg = hints.segs[si];
        var matched: i16 = -1;
        for (0..hints.n_edges) |ei| {
            if (@abs(hints.edges[ei].fpos - seg.pos) <= threshold_fu) {
                matched = @intCast(ei);
                break;
            }
        }
        if (matched < 0 and hints.n_edges < types.MAX_EDGES) {
            const ei = hints.n_edges;
            hints.n_edges += 1;
            hints.edges[ei] = AxisEdge{
                .fpos = seg.pos,
                .opos = seg.pos * scale,
                .pos = seg.pos * scale,
                .scale = scale,
                .is_round = seg.is_round,
                .is_serif = false,
                .blue_idx = -1,
                .link_idx = -1,
                .serif_idx = -1,
                .seg_start = 0,
                .seg_count = 0,
                .seg_indices = @splat(0),
            };
            matched = @intCast(ei);
        }
        if (matched >= 0) {
            const ei: usize = @intCast(matched);
            hints.segs[si].edge_idx = matched;
            if (hints.edges[ei].seg_count < 8) {
                hints.edges[ei].seg_indices[hints.edges[ei].seg_count] = si;
                hints.edges[ei].seg_count += 1;
            }
        }
    }

    // Transfer segment links onto edges
    for (0..hints.n_segs) |si| {
        const s = hints.segs[si];
        if (s.edge_idx >= 0 and s.link_idx >= 0) {
            const lj: usize = @intCast(s.link_idx);
            const le = hints.segs[lj].edge_idx;
            if (le >= 0 and le != s.edge_idx) {
                hints.edges[@intCast(s.edge_idx)].link_idx = le;
            }
        }
    }

    // Sort edges by fpos ascending (updating segment -> edge refs via remap)
    for (1..hints.n_edges) |i| {
        const key = hints.edges[i];
        var j: isize = @as(isize, @intCast(i)) - 1;
        while (j >= 0 and hints.edges[@intCast(j)].fpos > key.fpos) {
            hints.edges[@intCast(j + 1)] = hints.edges[@intCast(j)];
            j -= 1;
        }
        hints.edges[@intCast(j + 1)] = key;
    }

    // Recompute seg -> edge_idx & edge.link_idx after sort
    for (0..hints.n_edges) |ei| {
        hints.edges[ei].link_idx = -1;
        for (0..hints.edges[ei].seg_count) |k| {
            const si = hints.edges[ei].seg_indices[k];
            hints.segs[si].edge_idx = @intCast(ei);
        }
    }
    for (0..hints.n_segs) |si| {
        const s = hints.segs[si];
        if (s.edge_idx >= 0 and s.link_idx >= 0) {
            const lj: usize = @intCast(s.link_idx);
            const le = hints.segs[lj].edge_idx;
            if (le >= 0 and le != s.edge_idx) {
                hints.edges[@intCast(s.edge_idx)].link_idx = le;
            }
        }
    }

    // Snap horizontal edges to blue zones (FreeType af_latin_hint_edges)
    const blue_tol = 0.65 / scale;
    if (!hints.is_vertical_stems) {
        for (0..hints.n_edges) |ei| {
            var e = &hints.edges[ei];
            var best_b: i8 = -1;
            var best_d: f32 = blue_tol;
            for (0..types.NUM_BLUES) |bi| {
                const bz = metrics.blues[bi];
                if (!bz.active) continue;
                const target = if (e.is_round) bz.shoot_pos else bz.ref_pos;
                const d = @abs(e.fpos - target);
                if (d < best_d) {
                    best_d = d;
                    best_b = @intCast(bi);
                }
            }
            if (best_b >= 0) {
                const bz = metrics.blues[@intCast(best_b)];
                e.blue_idx = best_b;
                e.pos = if (e.is_round) bz.shoot_fit else bz.ref_fit;
            }
        }
    }

    // Grid-fit remaining stem pairs with minimum 1px stem thickness
    const std_w_px = (if (hints.is_vertical_stems) metrics.std_width_v else metrics.std_width_h) * scale;
    for (0..hints.n_edges) |ei| {
        var e = &hints.edges[ei];
        if (e.blue_idx >= 0) continue;
        if (e.link_idx >= 0) {
            const li: usize = @intCast(e.link_idx);
            const partner = &hints.edges[li];
            if (partner.blue_idx >= 0) {
                const dist = e.opos - partner.opos;
                var stem_w = roundPix(@abs(dist));
                if (stem_w < 1.0) stem_w = 1.0;
                if (@abs(stem_w - std_w_px) < 0.45 and std_w_px >= 1.0) {
                    stem_w = roundPix(std_w_px);
                }
                e.pos = if (dist >= 0) partner.pos + stem_w else partner.pos - stem_w;
            } else if (ei < li) {
                e.pos = roundPix(e.opos);
                var stem_w = roundPix(@abs(partner.opos - e.opos));
                if (stem_w < 1.0) stem_w = 1.0;
                hints.edges[li].pos = if (partner.opos >= e.opos) e.pos + stem_w else e.pos - stem_w;
            }
        } else {
            e.pos = roundPix(e.opos);
        }
    }
}
