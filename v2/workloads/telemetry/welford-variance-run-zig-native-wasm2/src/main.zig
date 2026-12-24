// Online Welford scaled mean and variance across streaming sensor batches.

const BATCH_LEN = 256;
const SCALE: i64 = 1024;

export fn benchmark() u32 {
    var raw: [BATCH_LEN]i32 = undefined;
    var batch: [BATCH_LEN]i32 = undefined;

    var seed: u32 = 0x57E1_F04D;
    var hash: u32 = 0x9E37_79B9;

    for (0..16) |b| {
        const base_offset: i32 = 100000 +% @as(i32, @intCast(b * 2500));
        for (0..BATCH_LEN) |i| {
            seed = seed *% 1664525 +% 1013904223;
            const noise: i32 = @as(i32, @intCast((seed >> 16) & 511)) -% 256;
            raw[i] = base_offset +% noise;
        }
        @memcpy(batch[0..BATCH_LEN], raw[0..BATCH_LEN]);

        var count: i64 = 0;
        var mean_fp: i64 = 0; // scaled by SCALE
        var m2_fp: i64 = 0; // sum of squared deviations (scaled by SCALE)

        for (0..BATCH_LEN) |i| {
            count += 1;
            const x_fp: i64 = @as(i64, batch[i]) *% SCALE;
            const delta1 = x_fp -% mean_fp;
            mean_fp +%= @divTrunc(delta1, count);
            const delta2 = x_fp -% mean_fp;
            m2_fp +%= @divTrunc(delta1 *% delta2, SCALE * SCALE);
        }

        const variance = @divTrunc(m2_fp, count - 1);
        const mean_u: u32 = @truncate(@as(u64, @bitCast(mean_fp)));
        const var_u: u32 = @truncate(@as(u64, @bitCast(variance)));
        hash = (hash *% 31) ^ mean_u ^ var_u;
    }
    return hash;
}
