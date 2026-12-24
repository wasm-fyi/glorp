const FRAME_BUF: usize = 2048;

var wire_src: [FRAME_BUF]u8 = undefined;
var wire_buf: [FRAME_BUF]u8 = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0x77736f63;
    var pos: usize = 0;
    var frame_cnt: u32 = 0;

    // Pack masked WebSocket frames (RFC 6455) into wire_src
    while (pos + 16 < FRAME_BUF) {
        seed = seed *% 1664525 +% 1013904223;
        var plen: usize = 16 +% @as(usize, @intCast((seed >> 24) & 127));
        if (pos + 8 + plen > FRAME_BUF) {
            plen = FRAME_BUF - pos - 8;
        }
        const opcode: u8 = @truncate(1 +% ((seed >> 20) & 1));
        wire_src[pos] = 0x80 | opcode; // FIN=1
        pos += 1;
        if (plen < 126) {
            wire_src[pos] = 0x80 | @as(u8, @truncate(plen)); // MASK=1
            pos += 1;
        } else {
            wire_src[pos] = 0x80 | 126;
            wire_src[pos + 1] = @truncate(plen >> 8);
            wire_src[pos + 2] = @truncate(plen & 0xff);
            pos += 3;
        }
        var mask: [4]u8 = undefined;
        var m: usize = 0;
        while (m < 4) : (m += 1) {
            seed = seed *% 1664525 +% 1013904223;
            mask[m] = @truncate(seed >> 24);
            wire_src[pos] = mask[m];
            pos += 1;
        }
        var j: usize = 0;
        while (j < plen) : (j += 1) {
            const plain: u8 = @truncate((j *% 13 +% frame_cnt *% 7) & 0xff);
            wire_src[pos] = plain ^ mask[j & 3];
            pos += 1;
        }
        frame_cnt +%= 1;
    }
    const total_len = pos;

    @memcpy(&wire_buf, &wire_src);

    // Parse frames and unmask payloads in place
    var acc: u32 = 2166136261;
    var cur: usize = 0;
    while (cur + 2 <= total_len) {
        const b0 = wire_buf[cur];
        const b1 = wire_buf[cur + 1];
        cur += 2;
        const masked = (b1 & 0x80) != 0;
        var plen: usize = b1 & 0x7f;
        if (plen == 126) {
            if (cur + 2 > total_len) break;
            plen = (@as(usize, wire_buf[cur]) << 8) | @as(usize, wire_buf[cur + 1]);
            cur += 2;
        }
        var mask: [4]u8 = .{ 0, 0, 0, 0 };
        if (masked) {
            if (cur + 4 > total_len) break;
            mask[0] = wire_buf[cur];
            mask[1] = wire_buf[cur + 1];
            mask[2] = wire_buf[cur + 2];
            mask[3] = wire_buf[cur + 3];
            cur += 4;
        }
        if (cur + plen > total_len) break;
        acc = (acc ^ @as(u32, b0)) *% 16777619;
        var j: usize = 0;
        while (j < plen) : (j += 1) {
            const unmasked = wire_buf[cur + j] ^ mask[j & 3];
            wire_buf[cur + j] = unmasked;
            acc = (acc ^ @as(u32, unmasked)) *% 16777619;
        }
        cur += plen;
    }
    return acc ^ frame_cnt;
}
