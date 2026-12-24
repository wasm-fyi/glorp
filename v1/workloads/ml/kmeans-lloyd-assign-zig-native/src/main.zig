const NPTS: usize = 128;
const KCLUST: usize = 8;
const DIM: usize = 4;

var pts_src: [NPTS * DIM]i32 = undefined;
var pts: [NPTS * DIM]i32 = undefined;
var centroids: [KCLUST * DIM]i32 = undefined;
var sums: [KCLUST * DIM]i32 = undefined;
var counts: [KCLUST]i32 = undefined;
var assign: [NPTS]u8 = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0x87654321;
    var p: usize = 0;
    while (p < NPTS) : (p += 1) {
        const base: i32 = @intCast((p & 7) * 60);
        var d: usize = 0;
        while (d < DIM) : (d += 1) {
            seed = seed *% 1664525 +% 1013904223;
            const jitter: i32 = @as(i32, @intCast((seed >> 24) & 63)) -% 32;
            pts_src[p * DIM + d] = base +% jitter +% @as(i32, @intCast(d * 17));
        }
    }
    @memcpy(&pts, &pts_src);

    var c: usize = 0;
    while (c < KCLUST * DIM) : (c += 1) {
        centroids[c] = pts[c];
    }

    var iter: u32 = 0;
    while (iter < 10) : (iter += 1) {
        c = 0;
        while (c < KCLUST * DIM) : (c += 1) {
            sums[c] = 0;
        }
        c = 0;
        while (c < KCLUST) : (c += 1) {
            counts[c] = 0;
        }

        p = 0;
        while (p < NPTS) : (p += 1) {
            var best_k: usize = 0;
            var best_dist: i32 = 0x7fffffff;
            c = 0;
            while (c < KCLUST) : (c += 1) {
                var dist: i32 = 0;
                var d: usize = 0;
                while (d < DIM) : (d += 1) {
                    const diff = pts[p * DIM + d] -% centroids[c * DIM + d];
                    dist +%= diff *% diff;
                }
                if (dist < best_dist) {
                    best_dist = dist;
                    best_k = c;
                }
            }
            assign[p] = @truncate(best_k);
            counts[best_k] +%= 1;
            var d: usize = 0;
            while (d < DIM) : (d += 1) {
                sums[best_k * DIM + d] +%= pts[p * DIM + d];
            }
        }

        c = 0;
        while (c < KCLUST) : (c += 1) {
            if (counts[c] > 0) {
                var d: usize = 0;
                while (d < DIM) : (d += 1) {
                    centroids[c * DIM + d] = @divTrunc(sums[c * DIM + d], counts[c]);
                }
            }
        }
    }

    var acc: u32 = 2166136261;
    p = 0;
    while (p < NPTS) : (p += 1) {
        acc = (acc ^ @as(u32, assign[p])) *% 16777619;
    }
    c = 0;
    while (c < KCLUST * DIM) : (c += 1) {
        acc = (acc ^ @as(u32, @bitCast(centroids[c]))) *% 16777619;
    }
    return acc;
}
