// Monotonic-deque sliding-window maxima and minima across 4,096 telemetry readings.

const N = 4096;
const WIN = 64;

var g_src: [N]i32 = undefined;
var g_data: [N]i32 = undefined;
var g_max_dq: [N]usize = undefined;
var g_min_dq: [N]usize = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0xDE00_4096;
    var cur: i32 = 500;
    for (0..N) |i| {
        seed = seed *% 1664525 +% 1013904223;
        const step: i32 = @as(i32, @intCast((seed >> 18) & 127)) -% 63;
        cur +%= step;
        g_src[i] = cur;
    }
    @memcpy(g_data[0..N], g_src[0..N]);

    var max_head: usize = 0;
    var max_tail: usize = 0;
    var min_head: usize = 0;
    var min_tail: usize = 0;
    var hash: u32 = 0x811C_9DC5;

    for (0..N) |i| {
        const val = g_data[i];

        while (max_head < max_tail and g_data[g_max_dq[max_tail - 1]] <= val) {
            max_tail -= 1;
        }
        g_max_dq[max_tail] = i;
        max_tail += 1;
        if (g_max_dq[max_head] + WIN <= i) max_head += 1;

        while (min_head < min_tail and g_data[g_min_dq[min_tail - 1]] >= val) {
            min_tail -= 1;
        }
        g_min_dq[min_tail] = i;
        min_tail += 1;
        if (g_min_dq[min_head] + WIN <= i) min_head += 1;

        if (i + 1 >= WIN) {
            const wmax = g_data[g_max_dq[max_head]];
            const wmin = g_data[g_min_dq[min_head]];
            const span = wmax -% wmin;
            hash = (hash *% 31) ^ @as(u32, @bitCast(span +% wmax));
        }
    }
    return hash;
}
