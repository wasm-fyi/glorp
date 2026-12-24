const NPKGS: usize = 128;
const REC_LEN: usize = 12;

var pkg_src: [NPKGS * REC_LEN]u8 = undefined;
var pkg_buf: [NPKGS * REC_LEN]u8 = undefined;

fn parseTriple(ptr: [*]const u8, len: usize) u32 {
    var parts: [3]u32 = .{ 0, 0, 0 };
    var p: usize = 0;
    var i: usize = 0;
    while (i < len and p < 3) : (i += 1) {
        const ch = ptr[i];
        if (ch == '.') {
            p += 1;
        } else if (ch >= '0' and ch <= '9') {
            parts[p] = parts[p] *% 10 +% @as(u32, ch - '0');
        } else {
            break;
        }
    }
    return ((parts[0] & 0xff) << 16) | ((parts[1] & 0xff) << 8) | (parts[2] & 0xff);
}

fn writeU8(buf: [*]u8, pos: usize, v: u32) usize {
    if (v >= 10) {
        buf[pos] = @truncate('0' + (v / 10));
        buf[pos + 1] = @truncate('0' + (v % 10));
        return pos + 2;
    }
    buf[pos] = @truncate('0' + v);
    return pos + 1;
}

export fn benchmark() u32 {
    var seed: u32 = 0x53454d56;
    var i: usize = 0;
    while (i < NPKGS) : (i += 1) {
        const base = i * REC_LEN;
        var k: usize = 0;
        while (k < REC_LEN) : (k += 1) {
            pkg_src[base + k] = 0;
        }
        seed = seed *% 1664525 +% 1013904223;
        const maj = (seed >> 28) & 3;
        const min = (seed >> 22) & 15;
        const pat = (seed >> 16) & 31;
        var p = base;
        p = writeU8(&pkg_src, p, maj);
        pkg_src[p] = '.';
        p += 1;
        p = writeU8(&pkg_src, p, min);
        pkg_src[p] = '.';
        p += 1;
        _ = writeU8(&pkg_src, p, pat);
    }

    @memcpy(&pkg_buf, &pkg_src);

    // Evaluate caret/range comparators: >=1.2.0 <2.0.0 and >=0.5.0 <1.4.0
    const r1_lo: u32 = (1 << 16) | (2 << 8) | 0;
    const r1_hi: u32 = (2 << 16) | (0 << 8) | 0;
    const r2_lo: u32 = (0 << 16) | (5 << 8) | 0;
    const r2_hi: u32 = (1 << 16) | (4 << 8) | 0;

    var acc: u32 = 2166136261;
    var best_r1: u32 = 0;
    var best_r2: u32 = 0;
    var match_cnt: u32 = 0;

    i = 0;
    while (i < NPKGS) : (i += 1) {
        const v = parseTriple(@ptrCast(&pkg_buf[i * REC_LEN]), REC_LEN);
        if (v >= r1_lo and v < r1_hi) {
            match_cnt +%= 1;
            if (v > best_r1) best_r1 = v;
        }
        if (v >= r2_lo and v < r2_hi) {
            match_cnt +%= 1;
            if (v > best_r2) best_r2 = v;
        }
        acc = (acc ^ v) *% 16777619;
    }
    return acc ^ best_r1 ^ best_r2 ^ (match_cnt << 16);
}
