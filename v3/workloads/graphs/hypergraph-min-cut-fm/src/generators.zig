const std = @import("std");
const hg_mod = @import("hypergraph.zig");

pub fn genMeshBusNetlist(alloc: std.mem.Allocator, seed: u64, rows: u32, cols: u32) !hg_mod.Hypergraph {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    const num_cells = rows * cols;
    const cw = try alloc.alloc(u32, num_cells);
    for (0..num_cells) |i| cw[i] = 1 + rand.uintLessThan(u32, 3);

    var nets = std.ArrayList([]const u32).empty;
    var net_w = std.ArrayList(u32).empty;

    for (0..rows) |r| {
        for (0..cols) |c| {
            const u: u32 = @intCast(r * cols + c);
            var buf = std.ArrayList(u32).empty;
            try buf.append(alloc, u);
            if (c + 1 < cols) try buf.append(alloc, u + 1);
            if (r + 1 < rows) try buf.append(alloc, u + cols);
            if (r + 1 < rows and c + 1 < cols) try buf.append(alloc, u + cols + 1);
            if (buf.items.len >= 2) {
                try nets.append(alloc, buf.items);
                try net_w.append(alloc, 1 + rand.uintLessThan(u32, 2));
            }
        }
    }
    // Row buses
    for (0..rows) |r| {
        var bus = std.ArrayList(u32).empty;
        for (0..cols) |c| {
            if (((r + c) & 1) == 0) try bus.append(alloc, @intCast(r * cols + c));
        }
        if (bus.items.len >= 2) {
            try nets.append(alloc, bus.items);
            try net_w.append(alloc, 2);
        }
    }

    return hg_mod.Hypergraph.build(alloc, num_cells, cw, nets.items, net_w.items);
}

pub fn genClusteredCircuit(alloc: std.mem.Allocator, seed: u64, clusters: u32, per_cluster: u32) !hg_mod.Hypergraph {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    const num_cells = clusters * per_cluster;
    const cw = try alloc.alloc(u32, num_cells);
    for (0..num_cells) |i| cw[i] = 1 + rand.uintLessThan(u32, 4);

    var nets = std.ArrayList([]const u32).empty;
    var net_w = std.ArrayList(u32).empty;

    for (0..clusters) |cl| {
        const base: u32 = @intCast(cl * per_cluster);
        for (0..per_cluster * 2) |_| {
            const k = 2 + rand.uintLessThan(usize, 4);
            const pins = try alloc.alloc(u32, k);
            for (0..k) |j| {
                pins[j] = base + rand.uintLessThan(u32, per_cluster);
            }
            try nets.append(alloc, pins);
            try net_w.append(alloc, 1 + rand.uintLessThan(u32, 3));
        }
    }
    // Sparse global nets connecting clusters
    for (0..clusters * 12) |_| {
        const k = 2 + rand.uintLessThan(usize, 4);
        const pins = try alloc.alloc(u32, k);
        for (0..k) |j| {
            pins[j] = rand.uintLessThan(u32, num_cells);
        }
        try nets.append(alloc, pins);
        try net_w.append(alloc, 1);
    }

    return hg_mod.Hypergraph.build(alloc, num_cells, cw, nets.items, net_w.items);
}

pub fn genRandomHypergraph(alloc: std.mem.Allocator, seed: u64, num_cells: u32, num_nets: u32) !hg_mod.Hypergraph {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    const cw = try alloc.alloc(u32, num_cells);
    for (0..num_cells) |i| cw[i] = 1 + rand.uintLessThan(u32, 5);

    var nets = std.ArrayList([]const u32).empty;
    var net_w = std.ArrayList(u32).empty;

    for (0..num_nets) |_| {
        const k = 2 + rand.uintLessThan(usize, 6);
        const pins = try alloc.alloc(u32, k);
        for (0..k) |j| {
            pins[j] = rand.uintLessThan(u32, num_cells);
        }
        try nets.append(alloc, pins);
        try net_w.append(alloc, 1 + rand.uintLessThan(u32, 3));
    }

    return hg_mod.Hypergraph.build(alloc, num_cells, cw, nets.items, net_w.items);
}
