const ROWS: usize = 4;
const COLS: usize = 128;

var sketch: [ROWS * COLS]u32 = undefined;
var snap: [ROWS * COLS]u32 = undefined;

fn rowHash(row: usize, key: u32) usize {
    const salts = [4]u32{ 0x9e3779b1, 0x85ebca77, 0xc2b2ae3d, 0x27d4eb2f };
    var h = (key ^ salts[row]) *% 0x165667b1;
    h ^= h >> 15;
    return @intCast(h & (COLS - 1));
}

export fn benchmark() u32 {
    var i: usize = 0;
    while (i < ROWS * COLS) : (i += 1) {
        sketch[i] = 0;
    }

    var seed: u32 = 0x31415926;
    var step: u32 = 0;
    while (step < 4096) : (step += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const r = (seed >> 16) & 255;
        // Zipf-like skewed key distribution
        const key: u32 = if (r < 96)
            (r & 7)
        else if (r < 176)
            8 +% (r & 31)
        else
            40 +% ((seed >> 8) & 255);
        const weight: u32 = 1 +% ((seed >> 28) & 3);

        var row: usize = 0;
        while (row < ROWS) : (row += 1) {
            const col = rowHash(row, key);
            sketch[row * COLS + col] +%= weight;
        }
    }

    @memcpy(&snap, &sketch);

    var acc: u32 = 2166136261;
    var q: u32 = 0;
    while (q < 300) : (q += 1) {
        var min_est: u32 = 0xffffffff;
        var row: usize = 0;
        while (row < ROWS) : (row += 1) {
            const col = rowHash(row, q);
            const v = snap[row * COLS + col];
            if (v < min_est) min_est = v;
        }
        acc = (acc ^ min_est) *% 16777619;
    }
    return acc;
}
