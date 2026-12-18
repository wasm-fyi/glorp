const std = @import("std");
const cms_mod = @import("cms.zig");

const CountMinHeavyHitters = cms_mod.CountMinHeavyHitters;
const HeavyHitter = cms_mod.HeavyHitter;

var scratch_buf: [64 * 1024]u8 = undefined;

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9E37_79B9_7F4A_7C15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xBF58_476D_1CE4_E5B9;
    z = (z ^ (z >> 27)) *% 0x94D0_49BB_1331_11EB;
    return z ^ (z >> 31);
}

fn descSort(_: void, a: HeavyHitter, b: HeavyHitter) bool {
    if (a.est != b.est) return a.est > b.est;
    return a.key < b.key;
}

fn runCore() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&scratch_buf);
    const alloc = fba.allocator();

    var tracker = try alloc.create(CountMinHeavyHitters);
    tracker.* = try CountMinHeavyHitters.init(alloc);

    var exact_heavy: [64]u32 = @splat(0);
    var rng: u64 = 0xC001_BEEF_2026_5432;

    const STREAM_LEN: usize = 36_000;
    var i: usize = 0;
    while (i < STREAM_LEN) : (i += 1) {
        const z = splitmix64(&rng);
        const roll = @as(u32, @truncate(z & 1023));
        const key: u64 = if (roll < 440)
            // Top-16 hot keys (all 1..16 appear frequently)
            1 + (@as(u64, roll) % 16)
        else if (roll < 560)
            // Warm keys 17..48
            17 + ((z >> 12) % 32)
        else
            // Long-tail query keys
            100 + ((z >> 20) % 18_000);

        const weight: u32 = 1 + @as(u32, @truncate((z >> 40) & 3));
        if (key < 64) {
            exact_heavy[@intCast(key)] += weight;
        }
        try tracker.update(alloc, key, weight);
    }

    // Verify Count-Min invariant: estimate >= exact frequency for every tracked key
    for (1..49) |k| {
        const est = tracker.query(@intCast(k));
        if (est < exact_heavy[k]) {
            return 0xDEAD_0001;
        }
    }

    // Extract & sort top-K heavy hitters descending
    const items = tracker.pq.items;
    std.mem.sort(HeavyHitter, items, {}, descSort);

    // Verify top-16 heavy hitters are captured in the top-32 heap
    var top16_found: u32 = 0;
    for (1..17) |target_k| {
        for (items) |it| {
            if (it.key == @as(u64, target_k)) {
                top16_found += 1;
                break;
            }
        }
    }
    if (top16_found < 16) return 0xDEAD_0002;

    var h = std.hash.Fnv1a_64.init();
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, tracker.total_weight, .little);
    h.update(&buf);

    for (items) |it| {
        std.mem.writeInt(u64, &buf, it.key, .little);
        h.update(&buf);
        std.mem.writeInt(u64, &buf, it.est, .little);
        h.update(&buf);
    }

    // Fold sketch table digest
    for (tracker.table) |row| {
        h.update(std.mem.sliceAsBytes(&row));
    }

    return h.final();
}

export fn benchmark() u64 {
    return runCore() catch 0xDEAD_FFFF;
}
