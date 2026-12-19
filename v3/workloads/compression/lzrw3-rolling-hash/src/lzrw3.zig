const std = @import("std");

extern "lzrw3_mem" fn dict_reset() void;
extern "lzrw3_mem" fn dict_get(idx: u32) u64;
extern "lzrw3_mem" fn dict_set(idx: u32, ptr: u64) void;
pub extern "lzrw3_mem" fn dict_digest() u64;

const FLAG_COMPRESS: u8 = 0;
const FLAG_COPY: u8 = 1;

inline fn lzrw3Hash(b0: u8, b1: u8, b2: u8) u32 {
    const a: u32 = (@as(u32, b0) << 4) ^ @as(u32, b1);
    const b: u32 = (a << 4) ^ @as(u32, b2);
    return ((40543 *% b) >> 4) & 0x0FFF;
}

/// Compress `src` using Ross Williams LZRW3 with stateless delayed hash updates
/// stored as raw 64-bit pointers in isolated multi-memory `$dict_mem`.
pub fn compress(src: []const u8, dst: []u8) usize {
    if (src.len == 0) return 0;

    dict_reset();
    const src_base: u64 = @intFromPtr(src.ptr);

    // Header: [0]=flag, [1..4]=orig_len (u32 LE)
    dst[0] = FLAG_COMPRESS;
    std.mem.writeInt(u32, dst[1..5], @intCast(src.len), .little);

    var out_pos: usize = 5;
    var pos: usize = 0;
    var unhashed: usize = 0;

    var ctrl_pos: usize = out_pos;
    out_pos += 2;
    var ctrl: u16 = 0;
    var ctrl_bit: u4 = 0;

    while (pos < src.len) {
        // Reserve space for worst-case literal/match + check against copy fallback
        if (out_pos + 4 >= dst.len or out_pos >= src.len + 5) {
            // Incompressible block -> copy fallback
            dst[0] = FLAG_COPY;
            std.mem.writeInt(u32, dst[1..5], @intCast(src.len), .little);
            @memcpy(dst[5 .. 5 + src.len], src);
            return 5 + src.len;
        }

        var match_len: usize = 0;
        var match_hash: u32 = 0;

        if (pos + 3 <= src.len) {
            match_hash = lzrw3Hash(src[pos], src[pos + 1], src[pos + 2]);
            const cand_ptr = dict_get(match_hash);
            if (cand_ptr != 0) {
                const cand_off: usize = @intCast(cand_ptr - src_base);
                if (cand_off + 3 <= pos and
                    src[cand_off] == src[pos] and
                    src[cand_off + 1] == src[pos + 1] and
                    src[cand_off + 2] == src[pos + 2])
                {
                    const max_len = @min(18, src.len - pos);
                    var m: usize = 3;
                    while (m < max_len and src[cand_off + m] == src[pos + m]) : (m += 1) {}
                    match_len = m;
                }
            }
        }

        if (match_len >= 3) {
            ctrl |= (@as(u16, 1) << ctrl_bit);
            const item: u16 = @intCast(((match_hash & 0x0FFF) << 4) | @as(u32, @intCast(match_len - 3)));
            std.mem.writeInt(u16, dst[out_pos..][0..2], item, .little);
            out_pos += 2;
            pos += match_len;
        } else {
            dst[out_pos] = src[pos];
            out_pos += 1;
            pos += 1;
        }

        // Stateless delayed hash update (lag 2 bytes so decoder has identical bytes!)
        while (unhashed + 3 <= pos) {
            const h_upd = lzrw3Hash(src[unhashed], src[unhashed + 1], src[unhashed + 2]);
            dict_set(h_upd, src_base + @as(u64, @intCast(unhashed)));
            unhashed += 1;
        }

        if (ctrl_bit == 15) {
            std.mem.writeInt(u16, dst[ctrl_pos..][0..2], ctrl, .little);
            ctrl_pos = out_pos;
            out_pos += 2;
            ctrl = 0;
            ctrl_bit = 0;
        } else {
            ctrl_bit += 1;
        }
    }

    if (ctrl_bit > 0) {
        std.mem.writeInt(u16, dst[ctrl_pos..][0..2], ctrl, .little);
    } else {
        out_pos -= 2; // unused trailing control word
    }

    if (out_pos >= src.len + 5) {
        dst[0] = FLAG_COPY;
        std.mem.writeInt(u32, dst[1..5], @intCast(src.len), .little);
        @memcpy(dst[5 .. 5 + src.len], src);
        return 5 + src.len;
    }

    return out_pos;
}

/// Decompress LZRW3 block updating the isolated `$dict_mem` 4096-entry table in lockstep.
pub fn decompress(src: []const u8, dst: []u8) ?usize {
    if (src.len < 5) return null;
    const flag = src[0];
    const orig_len: usize = @intCast(std.mem.readInt(u32, src[1..5], .little));
    if (orig_len > dst.len) return null;

    if (flag == FLAG_COPY) {
        if (src.len < 5 + orig_len) return null;
        @memcpy(dst[0..orig_len], src[5 .. 5 + orig_len]);
        return orig_len;
    }
    if (flag != FLAG_COMPRESS) return null;

    dict_reset();
    const dst_base: u64 = @intFromPtr(dst.ptr);

    var in_pos: usize = 5;
    var out_pos: usize = 0;
    var unhashed: usize = 0;

    while (out_pos < orig_len) {
        if (in_pos + 2 > src.len) return null;
        const ctrl = std.mem.readInt(u16, src[in_pos..][0..2], .little);
        in_pos += 2;

        var bit: u5 = 0;
        while (bit < 16 and out_pos < orig_len) : (bit += 1) {
            if (((ctrl >> @intCast(bit)) & 1) != 0) {
                if (in_pos + 2 > src.len) return null;
                const item = std.mem.readInt(u16, src[in_pos..][0..2], .little);
                in_pos += 2;
                const h: u32 = @intCast(item >> 4);
                const len: usize = @as(usize, item & 0x0F) + 3;
                const cand_ptr = dict_get(h);
                if (cand_ptr == 0 or cand_ptr < dst_base) return null;
                const cand_off: usize = @intCast(cand_ptr - dst_base);
                if (cand_off + 3 > out_pos or out_pos + len > orig_len) return null;
                for (0..len) |k| {
                    dst[out_pos + k] = dst[cand_off + k];
                }
                out_pos += len;
            } else {
                if (in_pos >= src.len) return null;
                dst[out_pos] = src[in_pos];
                in_pos += 1;
                out_pos += 1;
            }

            while (unhashed + 3 <= out_pos) {
                const h_upd = lzrw3Hash(dst[unhashed], dst[unhashed + 1], dst[unhashed + 2]);
                dict_set(h_upd, dst_base + @as(u64, @intCast(unhashed)));
                unhashed += 1;
            }
        }
    }

    return orig_len;
}
