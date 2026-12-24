// Write-ahead log (WAL) framing with CRC32 checksums and buffer-pool replay.

const PAGE_SIZE = 32;
const NUM_PAGES = 16;
const LOG_CAP = 2048;

fn crc32(data: []const u8) u32 {
    var c: u32 = 0xFFFF_FFFF;
    for (data) |b| {
        c ^= b;
        for (0..8) |_| {
            const mask = 0 -% (c & 1);
            c = (c >> 1) ^ (0xEDB8_8320 & mask);
        }
    }
    return ~c;
}

fn putU32(buf: []u8, off: usize, v: u32) void {
    buf[off] = @intCast(v & 0xFF);
    buf[off + 1] = @intCast((v >> 8) & 0xFF);
    buf[off + 2] = @intCast((v >> 16) & 0xFF);
    buf[off + 3] = @intCast((v >> 24) & 0xFF);
}

fn getU32(buf: []const u8, off: usize) u32 {
    return @as(u32, buf[off]) |
        (@as(u32, buf[off + 1]) << 8) |
        (@as(u32, buf[off + 2]) << 16) |
        (@as(u32, buf[off + 3]) << 24);
}

export fn benchmark() u32 {
    var wal: [LOG_CAP]u8 = undefined;
    var pool: [NUM_PAGES * PAGE_SIZE]u8 = undefined;
    var payload: [PAGE_SIZE]u8 = undefined;

    for (0..NUM_PAGES * PAGE_SIZE) |i| pool[i] = 0;

    var seed: u32 = 0x0A1C_9C32;
    var wpos: usize = 0;

    // Append 40 framed records: [page_id:u32][len:u32][crc:u32][payload...]
    for (0..40) |rec| {
        if (wpos + 12 + PAGE_SIZE > LOG_CAP) break;
        const pid: u32 = @intCast((seed >> 16) & (NUM_PAGES - 1));
        for (0..PAGE_SIZE) |i| {
            seed = seed *% 1664525 +% 1013904223;
            payload[i] = @intCast((seed >> 24) & 0xFF);
        }
        const sum = crc32(&payload);
        putU32(&wal, wpos, pid);
        putU32(&wal, wpos + 4, PAGE_SIZE);
        // Intentionally corrupt every 11th record to exercise torn-write rejection
        putU32(&wal, wpos + 8, if (rec % 11 == 5) sum ^ 1 else sum);
        @memcpy(wal[wpos + 12 .. wpos + 12 + PAGE_SIZE], payload[0..PAGE_SIZE]);
        wpos += 12 + PAGE_SIZE;
    }

    // Replay valid committed frames into buffer pool
    var rpos: usize = 0;
    var replayed: u32 = 0;
    var rejected: u32 = 0;
    while (rpos + 12 <= wpos) {
        const pid = getU32(&wal, rpos);
        const len = getU32(&wal, rpos + 4);
        const expected = getU32(&wal, rpos + 8);
        const start = rpos + 12;
        if (start + len > wpos) break;
        const actual = crc32(wal[start .. start + len]);
        if (actual == expected and pid < NUM_PAGES and len == PAGE_SIZE) {
            const dst_off = @as(usize, pid) * PAGE_SIZE;
            @memcpy(pool[dst_off .. dst_off + PAGE_SIZE], wal[start .. start + PAGE_SIZE]);
            replayed +%= 1;
        } else {
            rejected +%= 1;
        }
        rpos = start + len;
    }

    return crc32(&pool) ^ (replayed << 8) ^ rejected;
}
