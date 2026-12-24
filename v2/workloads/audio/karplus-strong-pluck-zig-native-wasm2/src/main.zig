// Karplus-Strong plucked-string waveguide with circular delay line and averaging low-pass filter.

fn nextRand(state: *u32) u32 {
    var x = state.*;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    state.* = x;
    return x;
}

export fn benchmark() u32 {
    const delay_len: usize = 96;
    const total_samples: usize = 2048;
    var delay: [delay_len]i32 = undefined;
    var snapshot: [delay_len]i32 = undefined;

    var rng: u32 = 0x51A7_93C1;
    for (0..delay_len) |i| {
        const r: i32 = @bitCast(nextRand(&rng));
        delay[i] = (r >> 16) -% (r >> 20);
    }

    var idx: usize = 0;
    var acc: u32 = 2166136261;
    var energy: i32 = 0;

    for (0..total_samples) |s| {
        const next_idx = if (idx + 1 == delay_len) 0 else idx + 1;
        const cur = delay[idx];
        const nxt = delay[next_idx];
        // Averaging low-pass filter with slight decay factor (255/256)
        const avg = (cur +% nxt) >> 1;
        const damped = (avg *% 255) >> 8;
        delay[idx] = damped;
        idx = next_idx;

        energy +%= if (damped < 0) -%damped else damped;
        acc ^= @as(u32, @bitCast(damped));
        acc *%= 16777619;

        if (s == 1024) {
            @memcpy(&snapshot, &delay);
        }
    }

    // Fold mid-decay waveguide snapshot into output digest
    for (0..delay_len) |i| {
        const v: u32 = @bitCast(snapshot[i] +% delay[i]);
        acc ^= v +% @as(u32, @intCast(i));
        acc *%= 16777619;
    }

    return acc ^ @as(u32, @bitCast(energy));
}
