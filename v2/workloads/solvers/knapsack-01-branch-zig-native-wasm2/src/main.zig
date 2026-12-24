// 0/1 integer knapsack solver via 1D dynamic programming over capacity weights.

const MAX_CAP = 256;
const NUM_ITEMS = 48;

export fn benchmark() u32 {
    var dp: [MAX_CAP + 1]u32 = undefined;
    var dp_snapshot: [MAX_CAP + 1]u32 = undefined;
    var weights: [NUM_ITEMS]usize = undefined;
    var values: [NUM_ITEMS]u32 = undefined;

    var seed: u32 = 0x4B4E_4150;
    var hash: u32 = 0x811C_9DC5;

    for (0..24) |inst| {
        for (0..NUM_ITEMS) |i| {
            seed = seed *% 1664525 +% 1013904223;
            weights[i] = 3 + ((seed >> 16) & 31);
            seed = seed *% 1664525 +% 1013904223;
            values[i] = 10 +% ((seed >> 16) & 255);
        }

        for (0..MAX_CAP + 1) |c| dp[c] = 0;

        for (0..NUM_ITEMS) |i| {
            const w = weights[i];
            const v = values[i];
            var c: usize = MAX_CAP;
            while (c >= w) : (c -= 1) {
                const cand = dp[c - w] +% v;
                if (cand > dp[c]) dp[c] = cand;
                if (c == w) break;
            }
        }

        @memcpy(dp_snapshot[0 .. MAX_CAP + 1], dp[0 .. MAX_CAP + 1]);
        const cap_probe = 128 + ((inst * 11) & 127);
        hash = (hash *% 31) ^ dp_snapshot[MAX_CAP] ^ dp_snapshot[cap_probe];
    }
    return hash;
}
