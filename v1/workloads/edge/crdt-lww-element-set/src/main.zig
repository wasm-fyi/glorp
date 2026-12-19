const std = @import("std");
const hlc = @import("hlc.zig");
const lww = @import("lww_set.zig");

var g_heap_buf: [2 * 1024 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn verifyLaws(alloc: std.mem.Allocator) !bool {
    // 1. Verify HLC monotonicity under backward wall clock jump
    var c0 = hlc.HlcClock.init(1, 1000);
    const t1 = c0.tickLocal(1000);
    const t2 = c0.tickLocal(900); // backward jump
    const t3 = c0.receiveRemote(hlc.pack(1050, 4, 2), 950);
    if (!(t1 < t2 and t2 < t3)) return false;
    if (hlc.physOf(t3) != 1050 or hlc.logicalOf(t3) != 5) return false;

    // 2. Verify add_wins vs remove_wins tie-breaking on identical HLC timestamp
    const tie_ts = hlc.pack(2000, 7, 3);
    var s_add = lww.LwwElementSet.init(.add_wins);
    var s_rem = lww.LwwElementSet.init(.remove_wins);
    try s_add.add(alloc, 42, tie_ts);
    try s_add.remove(alloc, 42, tie_ts);
    try s_rem.add(alloc, 42, tie_ts);
    try s_rem.remove(alloc, 42, tie_ts);
    if (!s_add.contains(42) or s_rem.contains(42)) return false;

    // 3. Verify commutativity, associativity, and idempotence of LWW merge
    var a = lww.LwwElementSet.init(.add_wins);
    var b = lww.LwwElementSet.init(.add_wins);
    var c = lww.LwwElementSet.init(.add_wins);

    try a.add(alloc, 10, hlc.pack(100, 0, 1));
    try a.remove(alloc, 20, hlc.pack(102, 0, 1));
    try b.remove(alloc, 10, hlc.pack(101, 0, 2));
    try b.add(alloc, 30, hlc.pack(99, 2, 2));
    try c.add(alloc, 10, hlc.pack(101, 0, 3)); // higher node_id wins tie at (101, 0)
    try c.add(alloc, 20, hlc.pack(105, 0, 3));

    var ab = try a.clone(alloc);
    try ab.merge(alloc, &b);
    var ba = try b.clone(alloc);
    try ba.merge(alloc, &a);
    if ((try ab.canonicalDigest(alloc)) != (try ba.canonicalDigest(alloc))) return false;

    var abc1 = try ab.clone(alloc);
    try abc1.merge(alloc, &c);
    var bc = try b.clone(alloc);
    try bc.merge(alloc, &c);
    var abc2 = try a.clone(alloc);
    try abc2.merge(alloc, &bc);

    const d1 = try abc1.canonicalDigest(alloc);
    const d2 = try abc2.canonicalDigest(alloc);
    if (d1 != d2) return false;

    // Idempotence: merge(abc1, abc1) == abc1
    var idem = try abc1.clone(alloc);
    try idem.merge(alloc, &abc1);
    if ((try idem.canonicalDigest(alloc)) != d1) return false;

    return abc1.contains(10) and abc1.contains(20) and abc1.contains(30);
}

fn runEdgeKvCluster(alloc: std.mem.Allocator) !u64 {
    const NUM_POPS = 5;
    const NUM_KEYS = 512;
    const ROUNDS = 400;

    var clocks: [NUM_POPS]hlc.HlcClock = undefined;
    var sets: [NUM_POPS]lww.LwwElementSet = undefined;
    const skews = [NUM_POPS]i64{ 0, 120, -85, 210, -140 };

    for (0..NUM_POPS) |i| {
        const init_pt: u64 = @intCast(@as(i64, 1_700_000_000) + skews[i]);
        clocks[i] = hlc.HlcClock.init(@intCast(i + 1), init_pt);
        sets[i] = lww.LwwElementSet.init(.add_wins);
    }

    var rng: u64 = 0x435244545F4C5757;
    var hasher = std.hash.Fnv1a_64.init();

    for (0..ROUNDS) |r| {
        const base_ms: i64 = 1_700_000_000 + @as(i64, @intCast(r)) * 15;

        // Each round, every PoP executes 3 local mutations + occasional cross-PoP HLC propagation
        for (0..NUM_POPS) |p| {
            const wall_ms: u64 = @intCast(base_ms + skews[p]);
            for (0..3) |_| {
                const rnd = splitmix64(&rng);
                const key = (rnd % NUM_KEYS) + 1;
                const ts = clocks[p].tickLocal(wall_ms);
                if (((rnd >> 16) & 3) == 0) {
                    try sets[p].remove(alloc, key, ts);
                } else {
                    try sets[p].add(alloc, key, ts);
                }
            }
        }

        // Periodic anti-entropy gossip pairs (simulating partitions in rounds 100..150)
        if ((r % 5 == 0) and !(r >= 100 and r < 150)) {
            const src = r % NUM_POPS;
            const dst = (src + 1 + (r % 3)) % NUM_POPS;
            const dst_wall: u64 = @intCast(base_ms + skews[dst]);
            const sync_ts = clocks[dst].tickLocal(dst_wall);
            _ = clocks[src].receiveRemote(sync_ts, @intCast(base_ms + skews[src]));
            try sets[dst].merge(alloc, &sets[src]);
            try sets[src].merge(alloc, &sets[dst]);
        }

        if (r % 50 == 49) {
            for (0..NUM_POPS) |p| {
                const cnt = sets[p].activeCount();
                hasher.update(std.mem.asBytes(&cnt));
            }
        }
    }

    // Final full anti-entropy ring convergence (2 passes around ring)
    for (0..2) |_| {
        for (0..NUM_POPS) |p| {
            const next = (p + 1) % NUM_POPS;
            try sets[next].merge(alloc, &sets[p]);
        }
    }

    const expected_digest = try sets[0].canonicalDigest(alloc);
    for (1..NUM_POPS) |p| {
        const d = try sets[p].canonicalDigest(alloc);
        if (d != expected_digest) return 0xDEAD_0003;
    }

    hasher.update(std.mem.asBytes(&expected_digest));
    for (1..NUM_KEYS + 1) |k| {
        const present: u8 = if (sets[0].contains(@intCast(k))) 1 else 0;
        hasher.update(&[_]u8{present});
    }
    return hasher.final();
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    const ok = verifyLaws(alloc) catch return 0xDEAD_0001;
    if (!ok) return 0xDEAD_0002;

    return runEdgeKvCluster(alloc) catch return 0xDEAD_0004;
}
