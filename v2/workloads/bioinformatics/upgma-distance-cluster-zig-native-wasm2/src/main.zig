// UPGMA agglomerative clustering over pairwise evolutionary distance matrices.

export fn benchmark() u32 {
    const n: usize = 28;
    var orig_dist: [n * n]i32 = @splat(0);
    var dist: [n * n]i32 = undefined;
    var active: [n]bool = undefined;
    var sizes: [n]i32 = undefined;

    var rng: u32 = 0x9E37_79B9;
    for (0..n) |i| {
        for (i + 1..n) |j| {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            const d: i32 = @intCast((rng % 4000) + 100);
            orig_dist[i * n + j] = d;
            orig_dist[j * n + i] = d;
        }
    }

    var digest: u32 = 0x811C_9DC5;

    for (0..3) |round| {
        @memcpy(&dist, &orig_dist);
        for (0..n) |i| {
            active[i] = true;
            sizes[i] = 1;
        }
        // Perturb one row slightly per round to vary merge order
        for (0..n) |j| {
            if (j != round) {
                dist[round * n + j] +%= @as(i32, @intCast(round * 37));
                dist[j * n + round] = dist[round * n + j];
            }
        }

        // Perform n - 1 agglomerative UPGMA merges
        for (0..n - 1) |step| {
            var best_d: i32 = 2147483647;
            var bi: usize = 0;
            var bj: usize = 1;

            for (0..n) |i| {
                if (!active[i]) continue;
                for (i + 1..n) |j| {
                    if (!active[j]) continue;
                    const d = dist[i * n + j];
                    if (d < best_d) {
                        best_d = d;
                        bi = i;
                        bj = j;
                    }
                }
            }

            const si = sizes[bi];
            const sj = sizes[bj];
            const new_size = si +% sj;

            for (0..n) |k| {
                if (!active[k] or k == bi or k == bj) continue;
                const num = dist[bi * n + k] *% si +% dist[bj * n + k] *% sj;
                const avg = @divTrunc(num, new_size);
                dist[bi * n + k] = avg;
                dist[k * n + bi] = avg;
            }

            sizes[bi] = new_size;
            active[bj] = false;

            digest ^= @as(u32, @bitCast(best_d)) +% (@as(u32, @intCast(bi * 31 + bj + step)));
            digest *%= 0x0100_0193;
        }
    }

    return digest;
}
