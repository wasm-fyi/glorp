const std = @import("std");
const bg = @import("bitgrid.zig");

const GRID_W = bg.GRID_W;
const GRID_H = bg.GRID_H;
const NUM_CELLS = GRID_W * GRID_H;

pub const COST_ORTHO: u32 = 1000;
pub const COST_DIAG: u32 = 1414;

const OpenNode = struct {
    idx: u16,
    f: u32,
};

fn cmpOpen(_: void, a: OpenNode, b: OpenNode) std.math.Order {
    const o = std.math.order(a.f, b.f);
    if (o != .eq) return o;
    return std.math.order(a.idx, b.idx);
}

const MinHeap = std.PriorityQueue(OpenNode, void, cmpOpen);

pub const SearchResult = struct {
    cost: i64,
    expanded: u32,
    jump_points_in_path: u32,
    step_count: u32,
    path_hash: u64,
};

inline fn octile(x0: i32, y0: i32, x1: i32, y1: i32) u32 {
    const dx: u32 = @abs(x1 - x0);
    const dy: u32 = @abs(y1 - y0);
    const mn = @min(dx, dy);
    const mx = @max(dx, dy);
    return mn * COST_DIAG + (mx - mn) * COST_ORTHO;
}

inline fn stepCost(x0: i32, y0: i32, x1: i32, y1: i32) u32 {
    const dx: u32 = @abs(x1 - x0);
    const dy: u32 = @abs(y1 - y0);
    const diag = @min(dx, dy);
    const ortho = @max(dx, dy) - diag;
    return diag * COST_DIAG + ortho * COST_ORTHO;
}

inline fn signum(v: i32) i32 {
    if (v > 0) return 1;
    if (v < 0) return -1;
    return 0;
}

/// Iterative diagonal + bit-scanned cardinal jump function (Harabor & Grastien 2011).
fn jump(grid: *const bg.BitGrid, x0: i32, y0: i32, dx: i32, dy: i32, gx: i32, gy: i32) i32 {
    if (dy == 0) {
        const jx = grid.jumpHorizontal(x0, y0, dx, gx, gy);
        if (jx < 0) return -1;
        return y0 * @as(i32, GRID_W) + jx;
    }
    if (dx == 0) {
        const jy = grid.jumpVertical(x0, y0, dy, gx, gy);
        if (jy < 0) return -1;
        return jy * @as(i32, GRID_W) + x0;
    }

    var x = x0 + dx;
    var y = y0 + dy;
    while (grid.isWalkable(x, y)) {
        if (x == gx and y == gy) {
            return y * @as(i32, GRID_W) + x;
        }
        // Forced neighbors for diagonal motion
        if ((!grid.isWalkable(x - dx, y) and grid.isWalkable(x - dx, y + dy)) or
            (!grid.isWalkable(x, y - dy) and grid.isWalkable(x + dx, y - dy)))
        {
            return y * @as(i32, GRID_W) + x;
        }
        // Check cardinal horizontal & vertical jumps from (x, y)
        if (grid.jumpHorizontal(x, y, dx, gx, gy) >= 0 or
            grid.jumpVertical(x, y, dy, gx, gy) >= 0)
        {
            return y * @as(i32, GRID_W) + x;
        }
        x += dx;
        y += dy;
    }
    return -1;
}

fn collectPrunedNeighbors(
    grid: *const bg.BitGrid,
    x: i32,
    y: i32,
    px: i32,
    py: i32,
    out: *[8][2]i32,
) usize {
    var count: usize = 0;
    if (px < 0) {
        // Start node: all 8 walkable directions
        const dirs = [8][2]i32{
            .{ 1, 0 }, .{ -1, 0 }, .{ 0, 1 }, .{ 0, -1 },
            .{ 1, 1 }, .{ -1, 1 }, .{ 1, -1 }, .{ -1, -1 },
        };
        for (dirs) |d| {
            if (grid.isWalkable(x + d[0], y + d[1])) {
                out[count] = d;
                count += 1;
            }
        }
        return count;
    }

    const dx = signum(x - px);
    const dy = signum(y - py);

    if (dx != 0 and dy != 0) {
        // Diagonal arrival: natural neighbors (dx, 0), (0, dy), (dx, dy) + forced
        if (grid.isWalkable(x, y + dy)) {
            out[count] = .{ 0, dy };
            count += 1;
        }
        if (grid.isWalkable(x + dx, y)) {
            out[count] = .{ dx, 0 };
            count += 1;
        }
        if (grid.isWalkable(x + dx, y + dy)) {
            out[count] = .{ dx, dy };
            count += 1;
        }
        if (!grid.isWalkable(x - dx, y) and grid.isWalkable(x - dx, y + dy)) {
            out[count] = .{ -dx, dy };
            count += 1;
        }
        if (!grid.isWalkable(x, y - dy) and grid.isWalkable(x + dx, y - dy)) {
            out[count] = .{ dx, -dy };
            count += 1;
        }
    } else if (dx != 0) {
        // Horizontal arrival
        if (grid.isWalkable(x + dx, y)) {
            out[count] = .{ dx, 0 };
            count += 1;
        }
        if (!grid.isWalkable(x, y + 1) and grid.isWalkable(x + dx, y + 1)) {
            out[count] = .{ dx, 1 };
            count += 1;
        }
        if (!grid.isWalkable(x, y - 1) and grid.isWalkable(x + dx, y - 1)) {
            out[count] = .{ dx, -1 };
            count += 1;
        }
    } else if (dy != 0) {
        // Vertical arrival
        if (grid.isWalkable(x, y + dy)) {
            out[count] = .{ 0, dy };
            count += 1;
        }
        if (!grid.isWalkable(x + 1, y) and grid.isWalkable(x + 1, y + dy)) {
            out[count] = .{ 1, dy };
            count += 1;
        }
        if (!grid.isWalkable(x - 1, y) and grid.isWalkable(x - 1, y + dy)) {
            out[count] = .{ -1, dy };
            count += 1;
        }
    }

    return count;
}

pub fn solveJps(alloc: std.mem.Allocator, grid: *const bg.BitGrid, sx: i32, sy: i32, gx: i32, gy: i32) !SearchResult {
    if (!grid.isWalkable(sx, sy) or !grid.isWalkable(gx, gy)) {
        return .{ .cost = -1, .expanded = 0, .jump_points_in_path = 0, .step_count = 0, .path_hash = 0 };
    }

    const g_score = try alloc.alloc(u32, NUM_CELLS);
    const parent = try alloc.alloc(i32, NUM_CELLS);
    const closed = try alloc.alloc(u8, NUM_CELLS);
    @memset(g_score, std.math.maxInt(u32));
    @memset(parent, -1);
    @memset(closed, 0);

    var pq = MinHeap.empty;
    try pq.ensureTotalCapacity(alloc, 2048);

    const start_idx: usize = @intCast(sy * @as(i32, GRID_W) + sx);
    const goal_idx: usize = @intCast(gy * @as(i32, GRID_W) + gx);

    g_score[start_idx] = 0;
    try pq.push(alloc, .{ .idx = @intCast(start_idx), .f = octile(sx, sy, gx, gy) });

    var expanded: u32 = 0;
    var dirs: [8][2]i32 = undefined;

    while (pq.pop()) |top| {
        const u: usize = top.idx;
        if (closed[u] != 0) continue;
        closed[u] = 1;
        expanded += 1;

        if (u == goal_idx) {
            // Reconstruct jump-point chain & count concrete grid steps + hash
            var chain_len: u32 = 0;
            var step_count: u32 = 0;
            var h = std.hash.Fnv1a_64.init();
            var cur: i32 = @intCast(u);
            while (cur != -1) {
                chain_len += 1;
                const cx = @mod(cur, @as(i32, GRID_W));
                const cy = @divTrunc(cur, @as(i32, GRID_W));
                var b: [4]u8 = .{
                    @intCast(cx & 0xFF),
                    @intCast((cx >> 8) & 0xFF),
                    @intCast(cy & 0xFF),
                    @intCast((cy >> 8) & 0xFF),
                };
                h.update(&b);
                const p = parent[@intCast(cur)];
                if (p != -1) {
                    const px = @mod(p, @as(i32, GRID_W));
                    const py = @divTrunc(p, @as(i32, GRID_W));
                    const adx: u32 = @abs(cx - px);
                    const ady: u32 = @abs(cy - py);
                    step_count += @max(adx, ady);
                }
                cur = p;
            }
            return .{
                .cost = @intCast(g_score[goal_idx]),
                .expanded = expanded,
                .jump_points_in_path = chain_len,
                .step_count = step_count,
                .path_hash = h.final(),
            };
        }

        const ux: i32 = @intCast(u % GRID_W);
        const uy: i32 = @intCast(u / GRID_W);
        const p = parent[u];
        const px: i32 = if (p >= 0) @mod(p, @as(i32, GRID_W)) else -1;
        const py: i32 = if (p >= 0) @divTrunc(p, @as(i32, GRID_W)) else -1;

        const ndirs = collectPrunedNeighbors(grid, ux, uy, px, py, &dirs);
        for (0..ndirs) |i| {
            const jp = jump(grid, ux, uy, dirs[i][0], dirs[i][1], gx, gy);
            if (jp < 0) continue;
            const jpu: usize = @intCast(jp);
            if (closed[jpu] != 0) continue;

            const jx: i32 = @intCast(jpu % GRID_W);
            const jy: i32 = @intCast(jpu / GRID_W);
            const ng = g_score[u] + stepCost(ux, uy, jx, jy);
            if (ng < g_score[jpu]) {
                g_score[jpu] = ng;
                parent[jpu] = @intCast(u);
                try pq.push(alloc, .{ .idx = @intCast(jpu), .f = ng + octile(jx, jy, gx, gy) });
            }
        }
    }

    return .{ .cost = -1, .expanded = expanded, .jump_points_in_path = 0, .step_count = 0, .path_hash = 0 };
}

/// Reference flat 8-connected A* using the exact same cost metric for KAT verification.
pub fn solveAstarRef(alloc: std.mem.Allocator, grid: *const bg.BitGrid, sx: i32, sy: i32, gx: i32, gy: i32) !SearchResult {
    if (!grid.isWalkable(sx, sy) or !grid.isWalkable(gx, gy)) {
        return .{ .cost = -1, .expanded = 0, .jump_points_in_path = 0, .step_count = 0, .path_hash = 0 };
    }

    const g_score = try alloc.alloc(u32, NUM_CELLS);
    const closed = try alloc.alloc(u8, NUM_CELLS);
    @memset(g_score, std.math.maxInt(u32));
    @memset(closed, 0);

    var pq = MinHeap.empty;
    try pq.ensureTotalCapacity(alloc, 4096);

    const start_idx: usize = @intCast(sy * @as(i32, GRID_W) + sx);
    const goal_idx: usize = @intCast(gy * @as(i32, GRID_W) + gx);

    g_score[start_idx] = 0;
    try pq.push(alloc, .{ .idx = @intCast(start_idx), .f = octile(sx, sy, gx, gy) });

    var expanded: u32 = 0;
    const dirs = [8][2]i32{
        .{ 1, 0 }, .{ -1, 0 }, .{ 0, 1 }, .{ 0, -1 },
        .{ 1, 1 }, .{ -1, 1 }, .{ 1, -1 }, .{ -1, -1 },
    };

    while (pq.pop()) |top| {
        const u: usize = top.idx;
        if (closed[u] != 0) continue;
        closed[u] = 1;
        expanded += 1;
        if (u == goal_idx) {
            return .{
                .cost = @intCast(g_score[goal_idx]),
                .expanded = expanded,
                .jump_points_in_path = 0,
                .step_count = 0,
                .path_hash = 0,
            };
        }

        const ux: i32 = @intCast(u % GRID_W);
        const uy: i32 = @intCast(u / GRID_W);
        for (dirs) |d| {
            const nx = ux + d[0];
            const ny = uy + d[1];
            if (!grid.isWalkable(nx, ny)) continue;
            const v: usize = @intCast(ny * @as(i32, GRID_W) + nx);
            if (closed[v] != 0) continue;
            const sc: u32 = if (d[0] != 0 and d[1] != 0) COST_DIAG else COST_ORTHO;
            const ng = g_score[u] + sc;
            if (ng < g_score[v]) {
                g_score[v] = ng;
                try pq.push(alloc, .{ .idx = @intCast(v), .f = ng + octile(nx, ny, gx, gy) });
            }
        }
    }
    return .{ .cost = -1, .expanded = expanded, .jump_points_in_path = 0, .step_count = 0, .path_hash = 0 };
}
