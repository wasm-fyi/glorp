// 64-frame LRU page buffer pool over Zipfian page accesses tracking hits/evictions.

const FRAMES = 64;
const NIL: usize = 0xFFFF;

export fn benchmark() u32 {
    var page_id: [FRAMES]u32 = undefined;
    var prev: [FRAMES]usize = undefined;
    var next: [FRAMES]usize = undefined;
    var snap_pages: [FRAMES]u32 = undefined;

    for (0..FRAMES) |i| {
        page_id[i] = 0xFFFF_FFFF;
        prev[i] = if (i == 0) NIL else i - 1;
        next[i] = if (i + 1 == FRAMES) NIL else i + 1;
    }
    var head: usize = 0;
    var tail: usize = FRAMES - 1;

    var seed: u32 = 0x1900_CAFE;
    var hits: u32 = 0;
    var evictions: u32 = 0;

    for (0..1500) |_| {
        seed = seed *% 1664525 +% 1013904223;
        const u = (seed >> 16) & 255;
        // Skewed Zipfian-like distribution across 192 pages
        const pid: u32 = if (u < 140)
            (u & 31)
        else if (u < 220)
            32 +% ((u -% 140) & 63)
        else
            96 +% (u -% 220);

        var found: usize = NIL;
        for (0..FRAMES) |i| {
            if (page_id[i] == pid) {
                found = i;
                break;
            }
        }

        const slot: usize = if (found != NIL) blk: {
            hits +%= 1;
            break :blk found;
        } else blk: {
            if (page_id[tail] != 0xFFFF_FFFF) evictions +%= 1;
            page_id[tail] = pid;
            break :blk tail;
        };

        // Move slot to MRU head
        if (slot != head) {
            const p = prev[slot];
            const n = next[slot];
            if (p != NIL) next[p] = n;
            if (n != NIL) prev[n] = p else tail = p;
            prev[slot] = NIL;
            next[slot] = head;
            prev[head] = slot;
            head = slot;
        }
    }

    @memcpy(snap_pages[0..FRAMES], page_id[0..FRAMES]);
    var hash: u32 = (hits << 16) ^ evictions;
    for (0..FRAMES) |i| {
        hash = (hash *% 31) ^ snap_pages[i];
    }
    return hash;
}
