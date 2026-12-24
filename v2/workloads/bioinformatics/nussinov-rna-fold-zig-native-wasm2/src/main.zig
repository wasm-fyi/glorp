// Nussinov dynamic programming for maximum RNA base-pair secondary structure counts.

fn canPair(a: u8, b: u8) bool {
    // 0=A, 1=U, 2=G, 3=C; canonical AU/UA, GC/CG, and wobble GU/UG
    return (a == 0 and b == 1) or (a == 1 and b == 0) or
        (a == 2 and b == 3) or (a == 3 and b == 2) or
        (a == 2 and b == 1) or (a == 1 and b == 2);
}

export fn benchmark() u32 {
    const n: usize = 44;
    const min_loop: usize = 3;
    var rna: [n]u8 = undefined;
    var rna_work: [n]u8 = undefined;
    var dp: [n * n]u16 = @splat(0);

    var acc: u32 = 0x1234_5678;
    var rng: u32 = 0x77AA_33CC;

    // Evaluate 4 synthetic RNA hairpins
    for (0..4) |trial| {
        for (0..n) |i| {
            rng = rng *% 1664525 +% 1013904223;
            rna[i] = @truncate((rng >> 24) & 3);
        }
        @memcpy(&rna_work, &rna);

        for (0..n * n) |idx| {
            dp[idx] = 0;
        }

        // Fill DP table by increasing subsequence length
        var span: usize = min_loop + 1;
        while (span < n) : (span += 1) {
            var i: usize = 0;
            while (i + span < n) : (i += 1) {
                const j = i + span;
                var best = dp[(i + 1) * n + j];
                const left = dp[i * n + (j - 1)];
                if (left > best) best = left;

                if (canPair(rna_work[i], rna_work[j])) {
                    const paired = dp[(i + 1) * n + (j - 1)] +% 1;
                    if (paired > best) best = paired;
                }

                var k: usize = i + 1;
                while (k < j) : (k += 1) {
                    const split = dp[i * n + k] +% dp[(k + 1) * n + j];
                    if (split > best) best = split;
                }
                dp[i * n + j] = best;
            }
        }

        const opt: u32 = dp[n - 1];
        acc ^= (opt << 12) +% @as(u32, @intCast(trial)) +% dp[n + (n - 2)];
        acc *%= 0x0100_0193;
    }

    return acc;
}
