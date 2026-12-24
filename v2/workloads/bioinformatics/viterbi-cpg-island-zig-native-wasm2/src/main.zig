// Log-scaled integer Viterbi HMM decoding for CpG island state paths over nucleotide streams.

export fn benchmark() u32 {
    const seq_len: usize = 384;
    const states: usize = 2; // 0 = background, 1 = CpG island
    var obs: [seq_len]u8 = undefined;
    var obs_work: [seq_len]u8 = undefined;
    var backptr: [seq_len * states]u8 = undefined;

    // Generate synthetic sequence with alternating AT-rich and CG-rich segments
    var rng: u32 = 0x55AA_1234;
    for (0..seq_len) |t| {
        rng = rng *% 1664525 +% 1013904223;
        const r = (rng >> 24) & 15;
        const in_island = ((t / 64) & 1) == 1;
        if (in_island) {
            // Higher probability of C(1) and G(2)
            obs[t] = if (r < 6) 1 else if (r < 12) 2 else if (r < 14) 0 else 3;
        } else {
            // Higher probability of A(0) and T(3)
            obs[t] = if (r < 6) 0 else if (r < 12) 3 else if (r < 14) 1 else 2;
        }
    }

    @memcpy(&obs_work, &obs);

    // Log-probabilities scaled by 100
    const trans = [states][states]i32{
        .{ -5, -299 },
        .{ -230, -11 },
    };
    const emit = [states][4]i32{
        .{ -98, -190, -190, -98 },
        .{ -195, -95, -95, -195 },
    };

    var dp = [states]i32{ emit[0][obs_work[0]], emit[1][obs_work[0]] };
    var next_dp = [states]i32{ 0, 0 };

    for (1..seq_len) |t| {
        const sym = obs_work[t];
        for (0..states) |cur| {
            const s0 = dp[0] +% trans[0][cur];
            const s1 = dp[1] +% trans[1][cur];
            if (s0 >= s1) {
                next_dp[cur] = s0 +% emit[cur][sym];
                backptr[t * states + cur] = 0;
            } else {
                next_dp[cur] = s1 +% emit[cur][sym];
                backptr[t * states + cur] = 1;
            }
        }
        dp = next_dp;
    }

    // Backtrack most likely CpG state path
    var state: u8 = if (dp[1] > dp[0]) 1 else 0;
    var island_count: u32 = 0;
    var hash: u32 = @bitCast(dp[state]);
    var t: usize = seq_len;
    while (t > 0) {
        t -= 1;
        island_count +%= state;
        hash ^= @as(u32, state) +% @as(u32, @intCast(t));
        hash *%= 0x0100_0193;
        state = backptr[t * states + state];
    }
    return hash ^ (island_count << 16);
}
