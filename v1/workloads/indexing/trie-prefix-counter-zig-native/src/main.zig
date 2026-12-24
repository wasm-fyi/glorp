const ALPHA: usize = 8;
const MAX_NODES: usize = 512;

var children: [MAX_NODES * ALPHA]u16 = undefined;
var counts: [MAX_NODES]u32 = undefined;
var counts_copy: [MAX_NODES]u32 = undefined;

export fn benchmark() u32 {
    var i: usize = 0;
    while (i < MAX_NODES * ALPHA) : (i += 1) {
        children[i] = 0;
    }
    i = 0;
    while (i < MAX_NODES) : (i += 1) {
        counts[i] = 0;
    }

    var next_node: u16 = 1;
    var seed: u32 = 0x2468ace1;
    var word: u32 = 0;
    while (word < 600) : (word += 1) {
        seed = seed *% 1664525 +% 1013904223;
        var cur: usize = 0;
        counts[cur] +%= 1;
        const len: u32 = 3 +% ((seed >> 28) & 3);
        var c: u32 = 0;
        while (c < len) : (c += 1) {
            const shift: u5 = @truncate((c *% 3) & 15);
            const sym: usize = @intCast(((seed >> shift) +% (word & 3)) & 7);
            const edge = cur * ALPHA + sym;
            var nxt = children[edge];
            if (nxt == 0) {
                if (next_node >= MAX_NODES) break;
                nxt = next_node;
                next_node +%= 1;
                children[edge] = nxt;
            }
            cur = nxt;
            counts[cur] +%= 1;
        }
    }

    @memcpy(&counts_copy, &counts);

    var acc: u32 = 2166136261;
    var q: u32 = 0;
    while (q < 128) : (q += 1) {
        var cur: usize = 0;
        var ok = true;
        var d: u32 = 0;
        while (d < 3) : (d += 1) {
            const shift: u5 = @truncate(d *% 3);
            const sym: usize = @intCast((q >> shift) & 7);
            const nxt = children[cur * ALPHA + sym];
            if (nxt == 0) {
                ok = false;
                break;
            }
            cur = nxt;
        }
        const res: u32 = if (ok) counts_copy[cur] else 0;
        acc = (acc ^ res) *% 16777619;
    }
    return acc ^ @as(u32, next_node);
}
