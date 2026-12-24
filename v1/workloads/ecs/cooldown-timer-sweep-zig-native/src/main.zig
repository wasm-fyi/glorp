// ECS ability cooldown timer sweep with zero-crossing state transitions and recharge scheduling.

export fn benchmark() u32 {
    const n_ent: usize = 256;
    const ticks: usize = 64;

    var timer: [n_ent]i32 = undefined;
    var base_cd: [n_ent]i32 = undefined;
    var state: [n_ent]u8 = undefined; // 0=ready, 1=active, 2=cooldown
    var charges: [n_ent]u8 = undefined;
    var timer_snap: [n_ent]i32 = undefined;

    var rng: u32 = 0x5511_99DD;
    for (0..n_ent) |i| {
        rng = rng *% 1664525 +% 1013904223;
        base_cd[i] = @as(i32, @intCast((rng >> 24) & 31)) +% 8;
        timer[i] = @as(i32, @intCast((rng >> 16) & 15)) +% 1;
        state[i] = @truncate((rng >> 12) % 3);
        charges[i] = @truncate(((rng >> 8) & 3) + 1);
    }

    var transitions: u32 = 0;
    var activations: u32 = 0;

    for (0..ticks) |t| {
        if (t == ticks / 2) {
            @memcpy(&timer_snap, &timer);
        }
        const dt: i32 = if ((t & 3) == 0) 3 else 2;
        for (0..n_ent) |i| {
            if (state[i] == 0) {
                // Ready: trigger ability if charges available
                if (charges[i] > 0) {
                    charges[i] -= 1;
                    state[i] = 1;
                    timer[i] = 4; // active duration
                    activations +%= 1;
                    transitions +%= 1;
                }
            } else {
                timer[i] -%= dt;
                if (timer[i] <= 0) {
                    transitions +%= 1;
                    if (state[i] == 1) {
                        // Active -> Cooldown
                        state[i] = 2;
                        timer[i] = base_cd[i];
                    } else {
                        // Cooldown -> Ready (regain charge)
                        state[i] = 0;
                        if (charges[i] < 4) charges[i] += 1;
                        timer[i] = 0;
                    }
                }
            }
        }
    }

    var digest: u32 = (transitions << 16) ^ activations;
    for (0..n_ent) |i| {
        const v: u32 = @bitCast(timer[i] +% timer_snap[i]);
        digest ^= v +% (@as(u32, state[i]) << 8) +% @as(u32, charges[i]);
        digest *%= 0x0100_0193;
    }
    return digest;
}
