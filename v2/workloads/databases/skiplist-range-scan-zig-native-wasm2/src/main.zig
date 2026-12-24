// Array-backed multi-level skip list insertion and bounded range-sum queries.

export fn benchmark() u32 {
    const max_nodes: usize = 160;
    const max_lvl: usize = 6;
    const nil: u16 = 0xFFFF;

    var keys: [max_nodes]i32 = @splat(0);
    var vals: [max_nodes]i32 = @splat(0);
    var next: [max_nodes * max_lvl]u16 = @splat(nil);

    // Node 0 is head sentinel
    keys[0] = -2147483647;
    var node_count: usize = 1;
    var cur_lvl: usize = 1;

    var rng: u32 = 0x61C8_8647;
    var update: [max_lvl]u16 = @splat(0);

    // Insert 128 deterministic keys
    for (0..128) |ins| {
        rng = rng *% 1664525 +% 1013904223;
        const k: i32 = @intCast((rng >> 14) % 2000);
        const v: i32 = @as(i32, @intCast(ins * 7 + 3));

        var x: u16 = 0;
        var lvl: usize = cur_lvl;
        while (lvl > 0) {
            lvl -= 1;
            while (next[@as(usize, x) * max_lvl + lvl] != nil and keys[next[@as(usize, x) * max_lvl + lvl]] < k) {
                x = next[@as(usize, x) * max_lvl + lvl];
            }
            update[lvl] = x;
        }

        const cand = next[@as(usize, x) * max_lvl];
        if (cand != nil and keys[cand] == k) {
            vals[cand] +%= v;
        } else if (node_count < max_nodes) {
            var new_lvl: usize = 1;
            rng = rng *% 1664525 +% 1013904223;
            var r = rng >> 16;
            while ((r & 1) != 0 and new_lvl < max_lvl) : (r >>= 1) {
                new_lvl += 1;
            }
            if (new_lvl > cur_lvl) {
                for (cur_lvl..new_lvl) |l| update[l] = 0;
                cur_lvl = new_lvl;
            }
            const id: u16 = @intCast(node_count);
            node_count += 1;
            keys[id] = k;
            vals[id] = v;
            for (0..new_lvl) |l| {
                const u = update[l];
                next[@as(usize, id) * max_lvl + l] = next[@as(usize, u) * max_lvl + l];
                next[@as(usize, u) * max_lvl + l] = id;
            }
        }
    }

    // Snapshot values array for immutable range-scan pass
    var vals_snap: [max_nodes]i32 = undefined;
    @memcpy(&vals_snap, &vals);

    // Execute 32 bounded range-sum scans [lo, hi]
    var digest: u32 = 0x811C_9DC5;
    for (0..32) |q| {
        const lo: i32 = @intCast((q * 57) % 1600);
        const hi: i32 = lo +% 350;

        var x: u16 = 0;
        var lvl: usize = cur_lvl;
        while (lvl > 0) {
            lvl -= 1;
            while (next[@as(usize, x) * max_lvl + lvl] != nil and keys[next[@as(usize, x) * max_lvl + lvl]] < lo) {
                x = next[@as(usize, x) * max_lvl + lvl];
            }
        }

        var cur = next[@as(usize, x) * max_lvl];
        var range_sum: i32 = 0;
        var count: u32 = 0;
        while (cur != nil and keys[cur] <= hi) {
            range_sum +%= vals_snap[cur];
            count +%= 1;
            cur = next[@as(usize, cur) * max_lvl];
        }
        digest ^= @as(u32, @bitCast(range_sum)) +% (count << 16);
        digest *%= 0x0100_0193;
    }

    return digest;
}
