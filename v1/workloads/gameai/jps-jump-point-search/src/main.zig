const std = @import("std");
const bg = @import("bitgrid.zig");
const jps = @import("jps.zig");

var heap_buf: [4 * 1024 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn buildObstacleMap(grid: *bg.BitGrid, mode: usize, seed: u64) void {
    grid.* = bg.BitGrid.initAllOpen();
    var rng = seed;

    // Outer perimeter walls
    for (0..bg.GRID_W) |x| {
        grid.setBlocked(@intCast(x), 0);
        grid.setBlocked(@intCast(x), bg.GRID_H - 1);
    }
    for (0..bg.GRID_H) |y| {
        grid.setBlocked(0, @intCast(y));
        grid.setBlocked(bg.GRID_W - 1, @intCast(y));
    }

    if (mode == 0) {
        // Long horizontal & vertical maze baffles with narrow 1-2 cell doorways
        for (0..18) |k| {
            const pos: i32 = @intCast(6 + k * 6);
            const gap1: i32 = @intCast(8 + (splitmix64(&rng) % (bg.GRID_W - 16)));
            const gap2: i32 = @intCast(8 + (splitmix64(&rng) % (bg.GRID_W - 16)));
            for (1..bg.GRID_W - 1) |i| {
                const c: i32 = @intCast(i);
                if (@abs(c - gap1) <= 1 or @abs(c - gap2) <= 1) continue;
                if ((k & 1) == 0) {
                    grid.setBlocked(c, pos);
                } else {
                    grid.setBlocked(pos, c);
                }
            }
        }
    } else if (mode == 1) {
        // Open arena with scattered rectangular rooms & pillars (classic JPS speed-up terrain)
        for (0..42) |_| {
            const rx: i32 = @intCast(4 + (splitmix64(&rng) % (bg.GRID_W - 18)));
            const ry: i32 = @intCast(4 + (splitmix64(&rng) % (bg.GRID_H - 18)));
            const rw: i32 = @intCast(3 + (splitmix64(&rng) % 10));
            const rh: i32 = @intCast(3 + (splitmix64(&rng) % 10));
            var yy = ry;
            while (yy < ry + rh) : (yy += 1) {
                var xx = rx;
                while (xx < rx + rw) : (xx += 1) {
                    grid.setBlocked(xx, yy);
                }
            }
        }
    } else {
        // Spiral / diagonal corridor obstacles
        for (0..64) |k| {
            const bx: i32 = @intCast(4 + (splitmix64(&rng) % (bg.GRID_W - 12)));
            const by: i32 = @intCast(4 + (splitmix64(&rng) % (bg.GRID_H - 12)));
            const len: i32 = @intCast(5 + (splitmix64(&rng) % 14));
            const horiz = (splitmix64(&rng) & 1) == 0;
            var s: i32 = 0;
            while (s < len) : (s += 1) {
                if (horiz) {
                    grid.setBlocked(bx + s, by);
                } else {
                    grid.setBlocked(bx, by + s);
                }
            }
            _ = k;
        }
    }
}

fn findOpenNear(grid: *const bg.BitGrid, tx: i32, ty: i32) [2]i32 {
    var r: i32 = 0;
    while (r < 20) : (r += 1) {
        var dy = -r;
        while (dy <= r) : (dy += 1) {
            var dx = -r;
            while (dx <= r) : (dx += 1) {
                const x = tx + dx;
                const y = ty + dy;
                if (grid.isWalkable(x, y)) return .{ x, y };
            }
        }
    }
    return .{ -1, -1 };
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    var grid: bg.BitGrid = undefined;
    var h: u64 = 14695981039346656037;

    // 1. KAT: Compare bit-scanned JPS exact optimal cost against standard A* on tricky maps
    for (0..3) |mode| {
        buildObstacleMap(&grid, mode, 0x123456789abcdef0 +% @as(u64, mode) *% 0x9e3779b97f4a7c15);
        const s = findOpenNear(&grid, 4, 4);
        const g = findOpenNear(&grid, 120, 120);
        if (s[0] < 0 or g[0] < 0) return 0xDEAD0001;

        fba.reset();
        const r_jps = jps.solveJps(fba.allocator(), &grid, s[0], s[1], g[0], g[1]) catch return 0xDEAD0002;
        fba.reset();
        const r_ast = jps.solveAstarRef(fba.allocator(), &grid, s[0], s[1], g[0], g[1]) catch return 0xDEAD0003;

        if (r_jps.cost != r_ast.cost) return 0xDEAD0004;
        if (r_jps.cost > 0 and r_jps.expanded >= r_ast.expanded) return 0xDEAD0005;

        h = fnvMix(h, @bitCast(r_jps.cost));
        h = fnvMix(h, r_jps.expanded);
        h = fnvMix(h, r_jps.jump_points_in_path);
        h = fnvMix(h, r_jps.path_hash);
    }

    // 2. Heavy batch: 3 terrain modes x 28 long-distance JPS pathfinding queries
    for (0..3) |mode| {
        var rng: u64 = 0xfedcba9876543210 +% @as(u64, mode) *% 0xbf58476d1ce4e5b9;
        buildObstacleMap(&grid, mode, rng);
        for (0..28) |_| {
            const rx0: i32 = @intCast(3 + (splitmix64(&rng) % (bg.GRID_W - 6)));
            const ry0: i32 = @intCast(3 + (splitmix64(&rng) % (bg.GRID_H - 6)));
            const rx1: i32 = @intCast(3 + (splitmix64(&rng) % (bg.GRID_W - 6)));
            const ry1: i32 = @intCast(3 + (splitmix64(&rng) % (bg.GRID_H - 6)));
            const s = findOpenNear(&grid, rx0, ry0);
            const g = findOpenNear(&grid, rx1, ry1);
            if (s[0] < 0 or g[0] < 0) continue;

            fba.reset();
            const r = jps.solveJps(fba.allocator(), &grid, s[0], s[1], g[0], g[1]) catch return 0xDEAD0006;
            h = fnvMix(h, @bitCast(r.cost));
            h = fnvMix(h, r.expanded);
            h = fnvMix(h, r.step_count);
            h = fnvMix(h, r.path_hash);
        }
    }

    return h;
}
