pub const MAX_INPUT_LEN = 6144;

fn splitmix32(s: u32) u32 {
    var z = s +% 0x9E3779B9;
    z = (z ^ (z >> 16)) *% 0x85EBCA6B;
    z = (z ^ (z >> 13)) *% 0xC2B2AE35;
    return z ^ (z >> 16);
}

pub fn generateCorpus(profile: u32, buf: []u8) usize {
    if (profile == 0) {
        // Structured config/telemetry records (high phrase reuse)
        const tmpl = "node=w1-east;region=us;status=ok;cpu=42;mem=73;queue=12;\n";
        const len: usize = 4096;
        var rng: u32 = 0x13572468;
        for (0..len) |i| {
            var ch = tmpl[i % tmpl.len];
            if (ch >= '0' and ch <= '9' and (i % 11) == 0) {
                rng = splitmix32(rng);
                ch = @as(u8, '0') + @as(u8, @intCast(rng % 10));
            }
            buf[i] = ch;
        }
        return len;
    } else if (profile == 1) {
        // Genomic DNA motif stream (4-symbol alphabet, deep trie branches)
        const bases = "ACGT";
        const motifs = [_][]const u8{
            "ACGTACGT", "GATTACA", "TTAGGG", "CCATGG", "AATTCCGG", "CGATCGAT",
        };
        const len: usize = 5120;
        var pos: usize = 0;
        var rng: u32 = 0x9E3779B9;
        while (pos < len) {
            rng = splitmix32(rng);
            if ((rng & 3) != 0) {
                const m = motifs[rng % motifs.len];
                for (m) |b| {
                    if (pos >= len) break;
                    buf[pos] = b;
                    pos += 1;
                }
            } else {
                buf[pos] = bases[(rng >> 8) & 3];
                pos += 1;
            }
        }
        return len;
    } else if (profile == 2) {
        // Repeated byte runs + binary protocol headers (tests trailing partial phrase at EOF!)
        const len: usize = 3077;
        var i: usize = 0;
        while (i < len) : (i += 1) {
            if (i < 1024) {
                buf[i] = @intCast((i / 7) & 0x0F);
            } else if (i < 2048) {
                buf[i] = if ((i % 19) == 0) 0xAA else 0x55;
            } else {
                buf[i] = @intCast((i * 13) & 0x3F);
            }
        }
        return len;
    } else {
        // Mixed high-entropy stream to trigger frequent dictionary resets
        const len: usize = 6144;
        var rng: u32 = 0xDEADBEEF;
        for (0..len) |i| {
            rng = splitmix32(rng);
            if ((i & 3) == 0) {
                buf[i] = @intCast(rng & 0xFF);
            } else {
                buf[i] = @intCast((rng >> 8) & 0x1F);
            }
        }
        return len;
    }
}
