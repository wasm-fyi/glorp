const std = @import("std");

pub const W: usize = 128;
pub const H: usize = 128;
pub const N: usize = W * H;
pub const MAX_LABELS: usize = 8192;

pub const RegionStats = struct {
    id: u32,
    area: u32,
    min_x: u16,
    min_y: u16,
    max_x: u16,
    max_y: u16,
    sum_x: u64,
    sum_y: u64,
    perimeter: u32,
};

pub const CclWorkspace = struct {
    mask: [N]u8,
    labels: [N]u32,
    parent: [MAX_LABELS]u32,
    remap: [MAX_LABELS]u32,
    regions: [MAX_LABELS]RegionStats,
};

inline fn findRoot(parent: *[MAX_LABELS]u32, start: u32) u32 {
    var x = start;
    while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
    }
    return x;
}

inline fn unionSmaller(parent: *[MAX_LABELS]u32, a: u32, b: u32) u32 {
    const ra = findRoot(parent, a);
    const rb = findRoot(parent, b);
    if (ra == rb) return ra;
    if (ra < rb) {
        parent[rb] = ra;
        return ra;
    } else {
        parent[ra] = rb;
        return rb;
    }
}

fn regionLessThan(_: void, a: RegionStats, b: RegionStats) bool {
    if (a.area != b.area) return a.area > b.area;
    if (a.min_y != b.min_y) return a.min_y < b.min_y;
    return a.min_x < b.min_x;
}

pub fn labelConnectedComponents(ws: *CclWorkspace) usize {
    @memset(&ws.labels, 0);
    ws.parent[0] = 0;
    ws.remap[0] = 0;
    var next_label: u32 = 1;

    // Pass 1: Provisional labeling & Union-Find equivalence recording (8-connected)
    for (0..H) |y| {
        const row = y * W;
        for (0..W) |x| {
            const idx = row + x;
            if (ws.mask[idx] == 0) continue;

            var neighbors: [4]u32 = .{ 0, 0, 0, 0 };
            var n_cnt: usize = 0;

            if (x > 0 and ws.labels[idx - 1] != 0) {
                neighbors[n_cnt] = ws.labels[idx - 1];
                n_cnt += 1;
            }
            if (y > 0) {
                const up = idx - W;
                if (x > 0 and ws.labels[up - 1] != 0) {
                    neighbors[n_cnt] = ws.labels[up - 1];
                    n_cnt += 1;
                }
                if (ws.labels[up] != 0) {
                    neighbors[n_cnt] = ws.labels[up];
                    n_cnt += 1;
                }
                if (x + 1 < W and ws.labels[up + 1] != 0) {
                    neighbors[n_cnt] = ws.labels[up + 1];
                    n_cnt += 1;
                }
            }

            if (n_cnt == 0) {
                if (next_label < MAX_LABELS) {
                    ws.parent[next_label] = next_label;
                    ws.labels[idx] = next_label;
                    next_label += 1;
                }
            } else {
                var root = findRoot(&ws.parent, neighbors[0]);
                for (1..n_cnt) |k| {
                    root = unionSmaller(&ws.parent, root, neighbors[k]);
                }
                ws.labels[idx] = root;
            }
        }
    }

    // Flatten equivalence tree and assign dense sequential region IDs 1..region_count
    var region_count: u32 = 0;
    for (1..next_label) |l| {
        const r = findRoot(&ws.parent, @intCast(l));
        ws.parent[l] = r;
        if (r == l) {
            region_count += 1;
            ws.remap[l] = region_count;
            ws.regions[region_count - 1] = RegionStats{
                .id = region_count,
                .area = 0,
                .min_x = @intCast(W),
                .min_y = @intCast(H),
                .max_x = 0,
                .max_y = 0,
                .sum_x = 0,
                .sum_y = 0,
                .perimeter = 0,
            };
        } else {
            ws.remap[l] = ws.remap[r];
        }
    }

    // Pass 2: Relabel grid to canonical IDs and accumulate bounding-box / centroid stats
    for (0..H) |y| {
        const row = y * W;
        const y16: u16 = @intCast(y);
        for (0..W) |x| {
            const idx = row + x;
            const prov = ws.labels[idx];
            if (prov == 0) continue;

            const cid = ws.remap[prov];
            ws.labels[idx] = cid;

            const reg = &ws.regions[cid - 1];
            const x16: u16 = @intCast(x);
            reg.area += 1;
            if (x16 < reg.min_x) reg.min_x = x16;
            if (x16 > reg.max_x) reg.max_x = x16;
            if (y16 < reg.min_y) reg.min_y = y16;
            if (y16 > reg.max_y) reg.max_y = y16;
            reg.sum_x += x;
            reg.sum_y += y;

            // 4-connected boundary perimeter count
            var b_cnt: u32 = 0;
            if (x == 0 or ws.mask[idx - 1] == 0) b_cnt += 1;
            if (x + 1 == W or ws.mask[idx + 1] == 0) b_cnt += 1;
            if (y == 0 or ws.mask[idx - W] == 0) b_cnt += 1;
            if (y + 1 == H or ws.mask[idx + W] == 0) b_cnt += 1;
            reg.perimeter += b_cnt;
        }
    }

    const n_regs: usize = @intCast(region_count);
    std.sort.pdq(RegionStats, ws.regions[0..n_regs], {}, regionLessThan);
    return n_regs;
}
