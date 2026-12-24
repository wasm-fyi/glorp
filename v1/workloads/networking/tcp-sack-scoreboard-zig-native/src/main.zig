const MAX_BLOCKS: usize = 64;

var blk_start: [MAX_BLOCKS]u32 = undefined;
var blk_end: [MAX_BLOCKS]u32 = undefined;
var snap_start: [MAX_BLOCKS]u32 = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0x50504354;
    var acc: u32 = 2166136261;

    var round: u32 = 0;
    while (round < 16) : (round += 1) {
        var count: usize = 0;
        var i: usize = 0;
        while (i < MAX_BLOCKS) : (i += 1) {
            blk_start[i] = 0;
            blk_end[i] = 0;
        }

        var pkt: u32 = 0;
        while (pkt < 120) : (pkt += 1) {
            seed = seed *% 1664525 +% 1013904223;
            const seg_s: u32 = 1000 +% (((seed >> 16) & 63) *% 100);
            const seg_e: u32 = seg_s +% 100 +% (((seed >> 24) & 3) *% 100);

            var ns = seg_s;
            var ne = seg_e;
            var pos: usize = 0;
            while (pos < count and blk_end[pos] < ns) : (pos += 1) {}

            var merge_end = pos;
            while (merge_end < count and blk_start[merge_end] <= ne) : (merge_end += 1) {
                if (blk_start[merge_end] < ns) ns = blk_start[merge_end];
                if (blk_end[merge_end] > ne) ne = blk_end[merge_end];
            }

            if (merge_end > pos) {
                blk_start[pos] = ns;
                blk_end[pos] = ne;
                const removed = merge_end - pos - 1;
                if (removed > 0) {
                    var k = pos + 1;
                    while (k + removed < count) : (k += 1) {
                        blk_start[k] = blk_start[k + removed];
                        blk_end[k] = blk_end[k + removed];
                    }
                    count -= removed;
                }
            } else if (count < MAX_BLOCKS) {
                var k = count;
                while (k > pos) : (k -= 1) {
                    blk_start[k] = blk_start[k - 1];
                    blk_end[k] = blk_end[k - 1];
                }
                blk_start[pos] = ns;
                blk_end[pos] = ne;
                count += 1;
            }
        }

        @memcpy(&snap_start, &blk_start);
        var covered: u32 = 0;
        i = 0;
        while (i < count) : (i += 1) {
            covered +%= blk_end[i] -% snap_start[i];
            acc = (acc ^ snap_start[i] ^ blk_end[i]) *% 16777619;
        }
        acc = (acc ^ covered ^ @as(u32, @intCast(count))) *% 16777619;
    }
    return acc;
}
