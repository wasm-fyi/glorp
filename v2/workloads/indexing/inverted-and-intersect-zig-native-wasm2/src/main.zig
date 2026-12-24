const N1: usize = 512;
const N2: usize = 1024;

var list_a_src: [N1]u32 = undefined;
var list_a: [N1]u32 = undefined;
var list_b: [N2]u32 = undefined;

fn gallopSearch(arr: [*]const u32, len: usize, start: usize, target: u32) usize {
    if (start >= len or arr[start] >= target) return start;
    var step: usize = 1;
    var lo: usize = start;
    var hi: usize = start + 1;
    while (hi < len and arr[hi] < target) {
        lo = hi;
        step <<= 1;
        hi = start + step;
        if (hi > len) hi = len;
    }
    var l = lo + 1;
    var r = hi;
    while (l < r) {
        const mid = l + ((r - l) >> 1);
        if (arr[mid] < target) {
            l = mid + 1;
        } else {
            r = mid;
        }
    }
    return l;
}

export fn benchmark() u32 {
    var cur: u32 = 10;
    var seed: u32 = 0x9e3779b9;
    var i: usize = 0;
    while (i < N1) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        cur +%= 1 +% ((seed >> 24) & 7);
        list_a_src[i] = cur;
    }
    @memcpy(&list_a, &list_a_src);

    cur = 5;
    i = 0;
    while (i < N2) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        cur +%= 1 +% ((seed >> 25) & 3);
        list_b[i] = cur;
    }

    var acc: u32 = 2166136261;
    var matches: u32 = 0;
    var round: u32 = 0;
    while (round < 8) : (round += 1) {
        var ia: usize = 0;
        var ib: usize = 0;
        while (ia < N1 and ib < N2) {
            const va = list_a[ia] +% round;
            ib = gallopSearch(&list_b, N2, ib, va);
            if (ib < N2 and list_b[ib] == va) {
                matches +%= 1;
                acc = (acc ^ va) *% 16777619;
                ib += 1;
            }
            ia += 1;
        }
    }
    return acc ^ (matches *% 2654435761);
}
