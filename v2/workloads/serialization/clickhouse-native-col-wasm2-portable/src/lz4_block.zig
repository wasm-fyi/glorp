const std = @import("std");
const CityHash64 = std.hash.CityHash64;

pub const METHOD_NONE: u8 = 0x02;
pub const METHOD_LZ4: u8 = 0x82;

pub const CompressError = error{
    CorruptStream,
    ChecksumMismatch,
    UnsupportedMethod,
    OutputTooSmall,
    OutOfMemory,
};

fn writeLenExt(gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), rem: usize) !void {
    var r = rem;
    while (r >= 255) {
        try out.append(gpa, 255);
        r -= 255;
    }
    try out.append(gpa, @intCast(r));
}

/// Real LZ4 raw block compressor using 4096-entry 4-byte hash table.
pub fn lz4CompressBlock(gpa: std.mem.Allocator, src: []const u8) ![]u8 {
    var out = std.ArrayListUnmanaged(u8).empty;
    if (src.len == 0) return out.toOwnedSlice(gpa);

    var table: [4096]u32 = @splat(0xFFFFFFFF);
    var anchor: usize = 0;
    var ip: usize = 0;
    const limit = if (src.len > 12) src.len - 12 else 0;

    while (ip < limit) {
        const seq = std.mem.readInt(u32, src[ip..][0..4], .little);
        const h: usize = @intCast(((seq *% 2654435761) >> 20) & 0xFFF);
        const ref_u32 = table[h];
        table[h] = @intCast(ip);

        if (ref_u32 != 0xFFFFFFFF) {
            const ref: usize = @intCast(ref_u32);
            if (ip > ref and ip - ref <= 65535) {
                const ref_seq = std.mem.readInt(u32, src[ref..][0..4], .little);
                if (ref_seq == seq) {
                    var mlen: usize = 4;
                    const max_m = @min(src.len - ip, src.len - ref);
                    while (mlen < max_m and src[ref + mlen] == src[ip + mlen]) {
                        mlen += 1;
                    }
                    const lit_len = ip - anchor;
                    const tok_lit: u8 = @intCast(@min(lit_len, 15));
                    const m_enc = mlen - 4;
                    const tok_m: u8 = @intCast(@min(m_enc, 15));
                    try out.append(gpa, (tok_lit << 4) | tok_m);
                    if (lit_len >= 15) try writeLenExt(gpa, &out, lit_len - 15);
                    if (lit_len > 0) try out.appendSlice(gpa, src[anchor .. anchor + lit_len]);

                    const off: u16 = @intCast(ip - ref);
                    var off_b: [2]u8 = undefined;
                    std.mem.writeInt(u16, &off_b, off, .little);
                    try out.appendSlice(gpa, &off_b);
                    if (m_enc >= 15) try writeLenExt(gpa, &out, m_enc - 15);

                    ip += mlen;
                    anchor = ip;
                    continue;
                }
            }
        }
        ip += 1;
    }

    // Final trailing literals
    const rem_lit = src.len - anchor;
    const tok_lit: u8 = @intCast(@min(rem_lit, 15));
    try out.append(gpa, tok_lit << 4);
    if (rem_lit >= 15) try writeLenExt(gpa, &out, rem_lit - 15);
    if (rem_lit > 0) try out.appendSlice(gpa, src[anchor..]);
    return out.toOwnedSlice(gpa);
}

pub fn lz4DecompressBlock(src: []const u8, dst: []u8) CompressError!void {
    var ip: usize = 0;
    var op: usize = 0;
    while (ip < src.len) {
        const tok = src[ip];
        ip += 1;
        var lit_len: usize = tok >> 4;
        if (lit_len == 15) {
            while (true) {
                if (ip >= src.len) return error.CorruptStream;
                const b = src[ip];
                ip += 1;
                lit_len += b;
                if (b != 255) break;
            }
        }
        if (ip + lit_len > src.len or op + lit_len > dst.len) return error.CorruptStream;
        @memcpy(dst[op .. op + lit_len], src[ip .. ip + lit_len]);
        ip += lit_len;
        op += lit_len;

        if (ip >= src.len) break;
        if (ip + 2 > src.len) return error.CorruptStream;
        const off = std.mem.readInt(u16, src[ip..][0..2], .little);
        ip += 2;
        if (off == 0 or off > op) return error.CorruptStream;

        var mlen: usize = (tok & 0x0F) + 4;
        if ((tok & 0x0F) == 15) {
            while (true) {
                if (ip >= src.len) return error.CorruptStream;
                const b = src[ip];
                ip += 1;
                mlen += b;
                if (b != 255) break;
            }
        }
        if (op + mlen > dst.len) return error.CorruptStream;
        var k: usize = 0;
        while (k < mlen) : (k += 1) {
            dst[op + k] = dst[op + k - off];
        }
        op += mlen;
    }
    if (op != dst.len) return error.CorruptStream;
}

fn computeFrameTag(header_and_payload: []const u8) [16]u8 {
    const h0 = CityHash64.hashWithSeed(header_and_payload, 0x9E3779B97F4A7C15);
    const h1 = CityHash64.hashWithSeeds(header_and_payload, 0xBF58476D1CE4E5B9, 0x94D049BB133111EB);
    var tag: [16]u8 = undefined;
    std.mem.writeInt(u64, tag[0..8], h0, .little);
    std.mem.writeInt(u64, tag[8..16], h1, .little);
    return tag;
}

/// Wraps raw Native block bytes in ClickHouse's 25-byte compressed block envelope:
/// [16-byte checksum][1B method (0x82 LZ4 | 0x02 NONE)][4B compressed_size_incl_9][4B raw_size][payload...]
pub fn wrapClickHouseCompressed(gpa: std.mem.Allocator, raw: []const u8) ![]u8 {
    const lz4_payload = try lz4CompressBlock(gpa, raw);
    const use_lz4 = lz4_payload.len < raw.len;
    const payload = if (use_lz4) lz4_payload else raw;
    const method: u8 = if (use_lz4) METHOD_LZ4 else METHOD_NONE;
    const comp_sz: u32 = @intCast(9 + payload.len);
    const raw_sz: u32 = @intCast(raw.len);

    var frame = try gpa.alloc(u8, 16 + comp_sz);
    frame[16] = method;
    std.mem.writeInt(u32, frame[17..21], comp_sz, .little);
    std.mem.writeInt(u32, frame[21..25], raw_sz, .little);
    @memcpy(frame[25..], payload);

    const tag = computeFrameTag(frame[16..]);
    @memcpy(frame[0..16], &tag);
    return frame;
}

pub fn unwrapClickHouseCompressed(gpa: std.mem.Allocator, frame: []const u8) CompressError![]u8 {
    if (frame.len < 25) return error.CorruptStream;
    const expected_tag = computeFrameTag(frame[16..]);
    if (!std.mem.eql(u8, frame[0..16], &expected_tag)) return error.ChecksumMismatch;

    const method = frame[16];
    const comp_sz = std.mem.readInt(u32, frame[17..21], .little);
    const raw_sz = std.mem.readInt(u32, frame[21..25], .little);
    if (comp_sz < 9 or 16 + @as(usize, comp_sz) != frame.len) return error.CorruptStream;

    const payload = frame[25..];
    const out = try gpa.alloc(u8, raw_sz);
    if (method == METHOD_NONE) {
        if (payload.len != raw_sz) return error.CorruptStream;
        @memcpy(out, payload);
    } else if (method == METHOD_LZ4) {
        try lz4DecompressBlock(payload, out);
    } else {
        return error.UnsupportedMethod;
    }
    return out;
}
