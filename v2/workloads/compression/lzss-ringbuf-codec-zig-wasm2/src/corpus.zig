const Rng = struct {
    s: u32,

    fn init(seed: u32) Rng {
        return .{ .s = if (seed == 0) 0x9E37_79B9 else seed };
    }

    fn next(self: *Rng) u32 {
        var x = self.s;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.s = x;
        return x;
    }
};

fn appendSlice(buf: []u8, pos: *usize, limit: usize, s: []const u8) void {
    for (s) |b| {
        if (pos.* >= limit) return;
        buf[pos.*] = b;
        pos.* += 1;
    }
}

fn appendDec(buf: []u8, pos: *usize, limit: usize, value: u32) void {
    var tmp: [10]u8 = undefined;
    var n: usize = 0;
    var v = value;
    if (v == 0) {
        tmp[0] = '0';
        n = 1;
    } else {
        while (v > 0 and n < 10) : (n += 1) {
            tmp[n] = @intCast('0' + (v % 10));
            v /= 10;
        }
    }
    while (n > 0 and pos.* < limit) {
        n -= 1;
        buf[pos.*] = tmp[n];
        pos.* += 1;
    }
}

pub fn generateCorpus(buf: []u8, cap: usize, profile: u32) usize {
    const limit = @min(cap, buf.len);
    var rng = Rng.init(0x7F4A_7C15 *% (profile + 1));
    var pos: usize = 0;

    switch (profile) {
        0 => {
            // Structured XML telemetry documents (rich long matches + literals)
            var id: u32 = 100;
            while (pos + 160 < limit) : (id += 1) {
                appendSlice(buf, &pos, limit, "<packet id=\"");
                appendDec(buf, &pos, limit, id);
                appendSlice(buf, &pos, limit, "\" kind=\"sensor\" window=\"4096\"><temp>");
                appendDec(buf, &pos, limit, 200 + (rng.next() % 90));
                appendSlice(buf, &pos, limit, "</temp><press>");
                appendDec(buf, &pos, limit, 1005 + (rng.next() % 40));
                appendSlice(buf, &pos, limit, "</press></packet>\n");
            }
        },
        1 => {
            // Binary packet framing with periodic 64-byte repeating templates + jitter
            var frame: u32 = 0;
            while (pos < limit) : (frame += 1) {
                const sub = frame & 63;
                if (sub < 4) {
                    buf[pos] = if (sub == 0) 0xAA else if (sub == 1) 0x55 else @truncate(frame >> 6);
                } else if (sub < 48) {
                    buf[pos] = @truncate((sub *% 13) ^ 0x3C);
                } else {
                    buf[pos] = @truncate(rng.next() & 0x3F);
                }
                pos += 1;
            }
        },
        2 => {
            // Pseudo-assembly / bytecode stream with recurring prologues & epilogues
            const ops = [_][]const u8{
                "LOAD r0, [sp+8]; ",
                "ADD  r1, r0, #16; ",
                "CMP  r1, r2; ",
                "BNE  loop_head; ",
                "STORE [sp+12], r1; ",
                "CALL checksum_step; ",
            };
            var step: u32 = 0;
            while (pos + 32 < limit) : (step += 1) {
                const idx = if ((step & 7) < 5) (step % 4) else (rng.next() % ops.len);
                appendSlice(buf, &pos, limit, ops[idx]);
                if ((step & 3) == 3) appendSlice(buf, &pos, limit, "\n");
            }
        },
        3 => {
            // Space-padded fixed-width records (exercises Okumura initial ' ' ring-buffer prefill!)
            var row: u32 = 0;
            while (pos + 64 < limit) : (row += 1) {
                appendSlice(buf, &pos, limit, "        REC=");
                appendDec(buf, &pos, limit, 1000 + (row & 15));
                appendSlice(buf, &pos, limit, "        FLAG=OK         \n");
            }
        },
        4 => {
            // Mixed high-entropy + short deterministic echoes (stresses literal fallback & BST delete/insert)
            while (pos < limit) {
                if ((pos & 127) < 96) {
                    buf[pos] = @truncate(rng.next());
                    pos += 1;
                } else {
                    const echo_len = @min(16, limit - pos);
                    for (0..echo_len) |k| {
                        buf[pos + k] = @truncate(0xC0 + k);
                    }
                    pos += echo_len;
                }
            }
        },
        else => {
            // Long overlapping run + near-4096 boundary wrap-around stress
            while (pos < limit) {
                const phase = pos % 4093;
                if (phase < 1024) {
                    buf[pos] = @truncate(phase & 7);
                } else if (phase < 2048) {
                    buf[pos] = 'Z';
                } else {
                    buf[pos] = @truncate((phase *% 31) ^ (rng.next() & 3));
                }
                pos += 1;
            }
        },
    }
    return pos;
}
