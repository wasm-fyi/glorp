const std = @import("std");

/// OpenUSD Crate integer compression (`Usd_IntegerCompression` from OpenUSD integerCoding.cpp):
/// Encodes a sequence of i32/u32 values via consecutive deltas + most-common-delta mode +
/// 2-bit-per-element control codes (00=common, 01=i8, 10=i16, 11=i32), then LZ4-compresses
/// the resulting compact stream for maximum binary crate density.
pub fn encodeInts(gpa: std.mem.Allocator, vals: []const i32) ![]u8 {
    if (vals.len == 0) {
        return try gpa.alloc(u8, 0);
    }

    // Compute deltas and find most common delta via open-addressed frequency map
    const deltas = try gpa.alloc(i32, vals.len);
    var prev: i32 = 0;
    for (vals, 0..) |v, i| {
        deltas[i] = v -% prev;
        prev = v;
    }

    const common = findCommonDelta(deltas);

    // Format:
    //   [4B common_val (i32 LE)]
    //   [ceil(n/4) bytes control codes (2 bits per delta)]
    //   [payload bytes: 0, 1, 2, or 4 bytes per delta]
    const code_bytes = (vals.len + 3) / 4;
    var raw = std.ArrayListUnmanaged(u8).empty;
    try raw.ensureTotalCapacity(gpa, 4 + code_bytes + vals.len * 2);

    var hdr: [4]u8 = undefined;
    std.mem.writeInt(i32, &hdr, common, .little);
    try raw.appendSlice(gpa, &hdr);

    const code_start = raw.items.len;
    try raw.appendNTimes(gpa, 0, code_bytes);

    for (deltas, 0..) |d, i| {
        const byte_idx = code_start + (i >> 2);
        const shift: u3 = @intCast((i & 3) * 2);
        if (d == common) {
            // code 00: 0 bytes
        } else if (d >= -128 and d <= 127) {
            raw.items[byte_idx] |= (@as(u8, 1) << shift);
            try raw.append(gpa, @bitCast(@as(i8, @intCast(d))));
        } else if (d >= -32768 and d <= 32767) {
            raw.items[byte_idx] |= (@as(u8, 2) << shift);
            var b2: [2]u8 = undefined;
            std.mem.writeInt(i16, &b2, @intCast(d), .little);
            try raw.appendSlice(gpa, &b2);
        } else {
            raw.items[byte_idx] |= (@as(u8, 3) << shift);
            var b4: [4]u8 = undefined;
            std.mem.writeInt(i32, &b4, d, .little);
            try raw.appendSlice(gpa, &b4);
        }
    }

    // Wrap with LZ4 fast block compression (matching OpenUSD Crate's Usd_IntegerCompressionToBuffer)
    return try lz4Compress(gpa, raw.items);
}

pub fn decodeInts(gpa: std.mem.Allocator, compressed: []const u8, expected_count: usize) ![]i32 {
    if (expected_count == 0) {
        return try gpa.alloc(i32, 0);
    }
    const raw = try lz4Decompress(gpa, compressed);
    if (raw.len < 4) return error.CorruptIntStream;

    const common = std.mem.readInt(i32, raw[0..4], .little);
    const code_bytes = (expected_count + 3) / 4;
    if (4 + code_bytes > raw.len) return error.CorruptIntStream;

    const codes = raw[4 .. 4 + code_bytes];
    var vpos: usize = 4 + code_bytes;
    const out = try gpa.alloc(i32, expected_count);

    var acc: i32 = 0;
    for (0..expected_count) |i| {
        const shift: u3 = @intCast((i & 3) * 2);
        const code = (codes[i >> 2] >> shift) & 3;
        const delta: i32 = switch (code) {
            0 => common,
            1 => blk: {
                if (vpos + 1 > raw.len) return error.CorruptIntStream;
                const d: i8 = @bitCast(raw[vpos]);
                vpos += 1;
                break :blk @as(i32, d);
            },
            2 => blk: {
                if (vpos + 2 > raw.len) return error.CorruptIntStream;
                const d = std.mem.readInt(i16, raw[vpos..][0..2], .little);
                vpos += 2;
                break :blk @as(i32, d);
            },
            3 => blk: {
                if (vpos + 4 > raw.len) return error.CorruptIntStream;
                const d = std.mem.readInt(i32, raw[vpos..][0..4], .little);
                vpos += 4;
                break :blk d;
            },
            else => unreachable,
        };
        acc = acc +% delta;
        out[i] = acc;
    }
    return out;
}

fn findCommonDelta(deltas: []const i32) i32 {
    const TABLE_SIZE = 256;
    var keys: [TABLE_SIZE]i32 = @splat(0);
    var counts: [TABLE_SIZE]u32 = @splat(0);

    var best_val: i32 = 0;
    var best_cnt: u32 = 0;

    for (deltas) |d| {
        const u: u32 = @bitCast(d);
        var slot: usize = @intCast((u *% 2654435761) >> 24);
        var probes: usize = 0;
        while (probes < 8) : (probes += 1) {
            if (counts[slot] == 0 or keys[slot] == d) {
                keys[slot] = d;
                counts[slot] += 1;
                if (counts[slot] > best_cnt) {
                    best_cnt = counts[slot];
                    best_val = d;
                }
                break;
            }
            slot = (slot + 1) & (TABLE_SIZE - 1);
        }
    }
    return best_val;
}

/// Real LZ4 block compressor with 4-byte hash table + length-prefixed framing
/// Format: [u32 uncompressed_len][u8 compressed_flag (0=raw, 1=lz4)][payload...]
pub fn lz4Compress(gpa: std.mem.Allocator, src: []const u8) ![]u8 {
    var out = std.ArrayListUnmanaged(u8).empty;
    try out.ensureTotalCapacity(gpa, src.len + 16);

    var ulen_b: [4]u8 = undefined;
    std.mem.writeInt(u32, &ulen_b, @intCast(src.len), .little);
    try out.appendSlice(gpa, &ulen_b);

    if (src.len < 16) {
        try out.append(gpa, 0); // uncompressed
        try out.appendSlice(gpa, src);
        return out.items;
    }

    try out.append(gpa, 1); // lz4 compressed
    const payload_start = out.items.len;

    const HASH_LOG = 12;
    const HASH_SIZE = 1 << HASH_LOG;
    var hash_table: [HASH_SIZE]u32 = @splat(0);

    var ip: usize = 0;
    var anchor: usize = 0;
    const mflimit = src.len - 12;
    const matchlimit = src.len - 5;

    while (ip < mflimit) {
        const seq = std.mem.readInt(u32, src[ip..][0..4], .little);
        const h: usize = @intCast((seq *% 2654435761) >> (32 - HASH_LOG));
        const cand: usize = hash_table[h];
        hash_table[h] = @intCast(ip);

        if (cand < ip and ip - cand <= 65535 and cand + 4 <= src.len) {
            const cand_seq = std.mem.readInt(u32, src[cand..][0..4], .little);
            if (cand_seq == seq) {
                // Found match >= 4 bytes
                var match_len: usize = 4;
                while (ip + match_len < matchlimit and src[cand + match_len] == src[ip + match_len]) {
                    match_len += 1;
                }

                const lit_len = ip - anchor;
                const token_pos = out.items.len;
                const lit_nib: u8 = if (lit_len >= 15) 15 else @intCast(lit_len);
                const m_minus4 = match_len - 4;
                const match_nib: u8 = if (m_minus4 >= 15) 15 else @intCast(m_minus4);
                try out.append(gpa, (lit_nib << 4) | match_nib);
                _ = token_pos;

                if (lit_len >= 15) {
                    var rem = lit_len - 15;
                    while (rem >= 255) {
                        try out.append(gpa, 255);
                        rem -= 255;
                    }
                    try out.append(gpa, @intCast(rem));
                }
                if (lit_len > 0) {
                    try out.appendSlice(gpa, src[anchor .. anchor + lit_len]);
                }

                const offset: u16 = @intCast(ip - cand);
                var off_b: [2]u8 = undefined;
                std.mem.writeInt(u16, &off_b, offset, .little);
                try out.appendSlice(gpa, &off_b);

                if (m_minus4 >= 15) {
                    var rem = m_minus4 - 15;
                    while (rem >= 255) {
                        try out.append(gpa, 255);
                        rem -= 255;
                    }
                    try out.append(gpa, @intCast(rem));
                }

                ip += match_len;
                anchor = ip;
                continue;
            }
        }
        ip += 1;
    }

    // Emit final literals
    const last_lits = src.len - anchor;
    const last_nib: u8 = if (last_lits >= 15) 15 else @intCast(last_lits);
    try out.append(gpa, last_nib << 4);
    if (last_lits >= 15) {
        var rem = last_lits - 15;
        while (rem >= 255) {
            try out.append(gpa, 255);
            rem -= 255;
        }
        try out.append(gpa, @intCast(rem));
    }
    if (last_lits > 0) {
        try out.appendSlice(gpa, src[anchor..]);
    }

    // If compressed output expanded, fall back to stored block
    if (out.items.len - payload_start >= src.len) {
        out.shrinkRetainingCapacity(5);
        out.items[4] = 0;
        try out.appendSlice(gpa, src);
    }

    return out.items;
}

pub fn lz4Decompress(gpa: std.mem.Allocator, comp: []const u8) ![]u8 {
    if (comp.len < 5) return error.CorruptLz4Stream;
    const ulen: usize = std.mem.readInt(u32, comp[0..4], .little);
    const flag = comp[4];
    const src = comp[5..];

    if (flag == 0) {
        if (src.len != ulen) return error.CorruptLz4Stream;
        return try gpa.dupe(u8, src);
    }

    const dst = try gpa.alloc(u8, ulen);
    var ip: usize = 0;
    var op: usize = 0;

    while (ip < src.len) {
        const token = src[ip];
        ip += 1;

        var lit_len: usize = token >> 4;
        if (lit_len == 15) {
            while (ip < src.len) {
                const s = src[ip];
                ip += 1;
                lit_len += s;
                if (s != 255) break;
            }
        }
        if (ip + lit_len > src.len or op + lit_len > ulen) return error.CorruptLz4Stream;
        @memcpy(dst[op .. op + lit_len], src[ip .. ip + lit_len]);
        ip += lit_len;
        op += lit_len;

        if (ip >= src.len) break;

        if (ip + 2 > src.len) return error.CorruptLz4Stream;
        const offset: usize = std.mem.readInt(u16, src[ip..][0..2], .little);
        ip += 2;
        if (offset == 0 or offset > op) return error.CorruptLz4Stream;

        var match_len: usize = (token & 0x0f) + 4;
        if ((token & 0x0f) == 15) {
            while (ip < src.len) {
                const s = src[ip];
                ip += 1;
                match_len += s;
                if (s != 255) break;
            }
        }
        if (op + match_len > ulen) return error.CorruptLz4Stream;

        // Byte-by-byte copy handles overlapping RLE matches accurately
        var m_src = op - offset;
        for (0..match_len) |_| {
            dst[op] = dst[m_src];
            op += 1;
            m_src += 1;
        }
    }

    if (op != ulen) return error.CorruptLz4Stream;
    return dst;
}
