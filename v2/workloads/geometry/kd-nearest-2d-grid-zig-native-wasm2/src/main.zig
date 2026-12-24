const N: usize = 128;

var pts_x: [N]i32 = undefined;
var pts_y: [N]i32 = undefined;
var kd_x: [N]i32 = undefined;
var kd_y: [N]i32 = undefined;
var left_c: [N]i16 = undefined;
var right_c: [N]i16 = undefined;
var split_ax: [N]u8 = undefined;

fn swapPt(a: usize, b: usize) void {
    const tx = kd_x[a];
    const ty = kd_y[a];
    kd_x[a] = kd_x[b];
    kd_y[a] = kd_y[b];
    kd_x[b] = tx;
    kd_y[b] = ty;
}

fn buildKD(lo: usize, hi: usize, depth: u8) i16 {
    if (lo >= hi) return -1;
    const axis: u8 = depth & 1;
    // Insertion sort slice [lo..hi) along split axis to find exact median.
    var i = lo + 1;
    while (i < hi) : (i += 1) {
        var j = i;
        while (j > lo) : (j -= 1) {
            const prev = if (axis == 0) kd_x[j - 1] else kd_y[j - 1];
            const cur = if (axis == 0) kd_x[j] else kd_y[j];
            if (prev <= cur) break;
            swapPt(j - 1, j);
        }
    }
    const mid = lo + (hi - lo) / 2;
    split_ax[mid] = axis;
    left_c[mid] = buildKD(lo, mid, depth + 1);
    right_c[mid] = buildKD(mid + 1, hi, depth + 1);
    return @intCast(mid);
}

var best_dist: i64 = 0;
var best_idx: i16 = 0;

fn searchKD(node: i16, qx: i32, qy: i32) void {
    if (node < 0) return;
    const u: usize = @intCast(node);
    const dx: i64 = qx - kd_x[u];
    const dy: i64 = qy - kd_y[u];
    const d2 = dx * dx + dy * dy;
    if (d2 < best_dist) {
        best_dist = d2;
        best_idx = node;
    }
    const diff: i64 = if (split_ax[u] == 0) dx else dy;
    const near = if (diff < 0) left_c[u] else right_c[u];
    const far = if (diff < 0) right_c[u] else left_c[u];
    searchKD(near, qx, qy);
    if (diff * diff < best_dist) {
        searchKD(far, qx, qy);
    }
}

export fn benchmark() u32 {
    var rng: u32 = 0x13572468;
    for (0..N) |i| {
        rng = rng *% 1664525 +% 1013904223;
        pts_x[i] = @as(i32, @intCast((rng >> 16) % 2048)) - 1024;
        rng = rng *% 1664525 +% 1013904223;
        pts_y[i] = @as(i32, @intCast((rng >> 16) % 2048)) - 1024;
    }

    @memcpy(kd_x[0..N], pts_x[0..N]);
    @memcpy(kd_y[0..N], pts_y[0..N]);

    const root = buildKD(0, N, 0);

    var acc: u32 = 0x811c9dc5;
    for (0..512) |_| {
        rng = rng *% 1664525 +% 1013904223;
        const qx: i32 = @as(i32, @intCast((rng >> 16) % 2048)) - 1024;
        rng = rng *% 1664525 +% 1013904223;
        const qy: i32 = @as(i32, @intCast((rng >> 16) % 2048)) - 1024;
        best_dist = 0x7fffffffffffffff;
        best_idx = -1;
        searchKD(root, qx, qy);
        acc = (acc *% 16777619) ^ @as(u32, @truncate(@as(u64, @bitCast(best_dist)))) ^ @as(u32, @intCast(@as(i32, best_idx) + 1));
    }
    return acc;
}
