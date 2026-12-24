// ECS archetype table entity transfers with swap-remove compaction of trailing component slots.

export fn benchmark() u32 {
    const cap: usize = 160;

    // Archetype A: { entity, health, armor }
    var a_ent: [cap]u32 = undefined;
    var a_hp: [cap]i32 = undefined;
    var a_arm: [cap]i32 = undefined;
    var a_len: usize = 128;

    // Archetype B: { entity, health, armor, poisoned_ticks }
    var b_ent: [cap]u32 = @splat(0);
    var b_hp: [cap]i32 = @splat(0);
    var b_arm: [cap]i32 = @splat(0);
    var b_pois: [cap]i32 = @splat(0);
    var b_len: usize = 0;

    var rng: u32 = 0x4488_CC22;
    for (0..a_len) |i| {
        rng = rng *% 1664525 +% 1013904223;
        a_ent[i] = @intCast(i + 1);
        a_hp[i] = @as(i32, @intCast((rng >> 20) & 255)) +% 100;
        a_arm[i] = @as(i32, @intCast((rng >> 12) & 63));
    }

    var a_hp_snap: [cap]i32 = @splat(0);
    var migrations: u32 = 0;

    for (0..12) |step| {
        if (step == 6) {
            @memcpy(&a_hp_snap, &a_hp);
        }

        // Move matching entities from A -> B with swap-remove compaction
        var i: usize = 0;
        while (i < a_len) {
            a_hp[i] -%= 7;
            if ((a_hp[i] & 15) == (step & 15) and b_len < cap) {
                b_ent[b_len] = a_ent[i];
                b_hp[b_len] = a_hp[i];
                b_arm[b_len] = a_arm[i];
                b_pois[b_len] = 3;
                b_len += 1;
                migrations +%= 1;

                a_len -= 1;
                a_ent[i] = a_ent[a_len];
                a_hp[i] = a_hp[a_len];
                a_arm[i] = a_arm[a_len];
            } else {
                i += 1;
            }
        }

        // Tick poisoned entities in B; move recovered entities back to A
        var j: usize = 0;
        while (j < b_len) {
            b_hp[j] -%= 5;
            b_pois[j] -%= 1;
            if (b_pois[j] <= 0 and a_len < cap) {
                a_ent[a_len] = b_ent[j];
                a_hp[a_len] = b_hp[j];
                a_arm[a_len] = b_arm[j];
                a_len += 1;
                migrations +%= 1;

                b_len -= 1;
                b_ent[j] = b_ent[b_len];
                b_hp[j] = b_hp[b_len];
                b_arm[j] = b_arm[b_len];
                b_pois[j] = b_pois[b_len];
            } else {
                j += 1;
            }
        }
    }

    var digest: u32 = (migrations << 16) ^ @as(u32, @intCast(a_len * 31 + b_len));
    for (0..a_len) |i| {
        digest ^= a_ent[i] +% @as(u32, @bitCast(a_hp[i] +% a_hp_snap[i]));
        digest *%= 0x0100_0193;
    }
    for (0..b_len) |j| {
        digest ^= b_ent[j] +% @as(u32, @bitCast(b_hp[j] +% b_arm[j]));
        digest *%= 0x0100_0193;
    }
    return digest;
}
