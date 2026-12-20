const std = @import("std");
const hld = @import("hld.zig");

pub const Instance = struct {
    name: []const u8,
    n: usize,
    edges: []hld.Edge,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn makeGridWithTies(
    alloc: std.mem.Allocator,
    name: []const u8,
    rows: usize,
    cols: usize,
    seed: u64,
) !Instance {
    var st = seed;
    const n = rows * cols;
    var list: std.ArrayList(hld.Edge) = .empty;
    for (0..rows) |r| {
        for (0..cols) |c| {
            const u: u32 = @intCast(r * cols + c);
            if (c + 1 < cols) {
                const w: i64 = @intCast((splitmix64(&st) % 13) * 5 + 10);
                try list.append(alloc, .{ .u = u, .v = u + 1, .w = w });
            }
            if (r + 1 < rows) {
                const w: i64 = @intCast((splitmix64(&st) % 13) * 5 + 10);
                try list.append(alloc, .{ .u = u, .v = u + @as(u32, @intCast(cols)), .w = w });
            }
            if (r + 1 < rows and c + 1 < cols and ((r + c) & 1) == 0) {
                const w: i64 = @intCast((splitmix64(&st) % 19) * 5 + 15);
                try list.append(alloc, .{ .u = u, .v = u + @as(u32, @intCast(cols)) + 1, .w = w });
            }
        }
    }
    return .{ .name = name, .n = n, .edges = try list.toOwnedSlice(alloc) };
}

pub fn makeDenseClustered(
    alloc: std.mem.Allocator,
    name: []const u8,
    clusters: usize,
    per_cluster: usize,
    seed: u64,
) !Instance {
    var st = seed;
    const n = clusters * per_cluster;
    var list: std.ArrayList(hld.Edge) = .empty;
    for (0..clusters) |cl| {
        const base = cl * per_cluster;
        for (0..per_cluster) |i| {
            for (i + 1..per_cluster) |j| {
                if (((i * 7 + j * 13 + cl) % 3) != 0 or j == i + 1) {
                    const w: i64 = @intCast((splitmix64(&st) % 40) + 5);
                    try list.append(alloc, .{ .u = @intCast(base + i), .v = @intCast(base + j), .w = w });
                }
            }
        }
        // Bridge edges between clusters
        const next_cl = (cl + 1) % clusters;
        const next_base = next_cl * per_cluster;
        for (0..4) |b| {
            const u: u32 = @intCast(base + ((b * 5) % per_cluster));
            const v: u32 = @intCast(next_base + ((b * 7 + 1) % per_cluster));
            const w: i64 = @intCast(100 + (splitmix64(&st) % 25) * 4);
            try list.append(alloc, .{ .u = u, .v = v, .w = w });
        }
    }
    return .{ .name = name, .n = n, .edges = try list.toOwnedSlice(alloc) };
}

pub fn makeScaleFree(
    alloc: std.mem.Allocator,
    name: []const u8,
    n: usize,
    m_attach: usize,
    seed: u64,
) !Instance {
    var st = seed;
    var list: std.ArrayList(hld.Edge) = .empty;
    // Initial small clique
    const init_k = @min(n, m_attach + 1);
    for (0..init_k) |i| {
        for (i + 1..init_k) |j| {
            const w: i64 = @intCast((splitmix64(&st) % 64) + 1);
            try list.append(alloc, .{ .u = @intCast(i), .v = @intCast(j), .w = w });
        }
    }
    for (init_k..n) |u| {
        var picked: usize = 0;
        var tries: usize = 0;
        while (picked < m_attach and tries < m_attach * 4) : (tries += 1) {
            const v = @as(usize, @intCast(splitmix64(&st) % @as(u64, u)));
            const w: i64 = @intCast((splitmix64(&st) % 120) + 1);
            try list.append(alloc, .{ .u = @intCast(u), .v = @intCast(v), .w = w });
            picked += 1;
        }
        // Guarantee connectivity
        const prev: u32 = @intCast(u - 1);
        const w: i64 = @intCast((splitmix64(&st) % 50) + 1);
        try list.append(alloc, .{ .u = @intCast(u), .v = prev, .w = w });
    }
    return .{ .name = name, .n = n, .edges = try list.toOwnedSlice(alloc) };
}
