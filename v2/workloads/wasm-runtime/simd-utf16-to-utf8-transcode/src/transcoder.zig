const std = @import("std");

pub const TranscodeError = error{
    UnpairedHighSurrogate,
    UnpairedLowSurrogate,
    OutputBufferTooSmall,
    OddByteLength,
};

pub const TranscodeStats = struct {
    bytes_written: usize,
    ascii16_blocks: u32,
    bmp2_8_blocks: u32,
    scalar_codepoints: u32,
    surrogate_pairs: u32,
};

const V8u16 = @Vector(8, u16);
const V16u8 = @Vector(16, u8);
const V8u8 = @Vector(8, u8);

inline fn loadV8u16(ptr: [*]const u8) V8u16 {
    const p: *align(1) const V8u16 = @ptrCast(ptr);
    return p.*;
}

inline fn storeV16u8(ptr: [*]u8, vec: V16u8) void {
    const p: *align(1) V16u8 = @ptrCast(ptr);
    p.* = vec;
}

inline fn storeV8u8(ptr: [*]u8, vec: V8u8) void {
    const p: *align(1) V8u8 = @ptrCast(ptr);
    p.* = vec;
}

inline fn narrowAscii16(v0: V8u16, v1: V8u16) V16u8 {
    const b0: V16u8 = @bitCast(v0);
    const b1: V16u8 = @bitCast(v1);
    return @shuffle(u8, b0, b1, [16]i32{
        0, 2, 4, 6, 8, 10, 12, 14,
        -1, -3, -5, -7, -9, -11, -13, -15,
    });
}

inline fn narrowAscii8(v0: V8u16) V8u8 {
    return @truncate(v0);
}

inline fn encodeBmp2Lane8(v0: V8u16) V16u8 {
    const hi_shift: V8u16 = @splat(6);
    const lo_mask: V8u16 = @splat(0x003F);
    const lead_tag: V8u16 = @splat(0x00C0);
    const cont_tag: V8u16 = @splat(0x0080);

    const b0_16 = (v0 >> hi_shift) | lead_tag;
    const b1_16 = (v0 & lo_mask) | cont_tag;

    const b0_bytes: V16u8 = @bitCast(b0_16);
    const b1_bytes: V16u8 = @bitCast(b1_16);
    // Interleave even bytes of b0_bytes and b1_bytes -> [b0[0], b1[0], b0[1], b1[1], ...]
    return @shuffle(u8, b0_bytes, b1_bytes, [16]i32{
        0, -1, 2, -3, 4, -5, 6, -7,
        8, -9, 10, -11, 12, -13, 14, -15,
    });
}

pub fn transcodeUtf16LeToUtf8(src_bytes: []const u8, dst: []u8) TranscodeError!TranscodeStats {
    if ((src_bytes.len & 1) != 0) return error.OddByteLength;

    const n_units = src_bytes.len >> 1;
    var si: usize = 0;
    var di: usize = 0;
    var stats = TranscodeStats{
        .bytes_written = 0,
        .ascii16_blocks = 0,
        .bmp2_8_blocks = 0,
        .scalar_codepoints = 0,
        .surrogate_pairs = 0,
    };

    while (si < n_units) {
        // 16-code-unit (32-byte) pure ASCII SIMD128 fast path
        if (si + 16 <= n_units and di + 16 <= dst.len) {
            const v0 = loadV8u16(src_bytes.ptr + (si << 1));
            const v1 = loadV8u16(src_bytes.ptr + ((si + 8) << 1));
            const combined = v0 | v1;
            if ((@reduce(.Or, combined) & 0xFF80) == 0) {
                storeV16u8(dst.ptr + di, narrowAscii16(v0, v1));
                si += 16;
                di += 16;
                stats.ascii16_blocks += 1;
                continue;
            }
        }

        // 8-code-unit (16-byte) ASCII or pure 2-byte BMP SIMD128 fast path
        if (si + 8 <= n_units) {
            const v0 = loadV8u16(src_bytes.ptr + (si << 1));
            const or_all = @reduce(.Or, v0);
            if ((or_all & 0xFF80) == 0 and di + 8 <= dst.len) {
                storeV8u8(dst.ptr + di, narrowAscii8(v0));
                si += 8;
                di += 8;
                stats.scalar_codepoints += 8;
                continue;
            }
            if ((or_all & 0xF800) == 0 and @reduce(.Min, v0) >= 0x0080 and di + 16 <= dst.len) {
                storeV16u8(dst.ptr + di, encodeBmp2Lane8(v0));
                si += 8;
                di += 16;
                stats.bmp2_8_blocks += 1;
                continue;
            }
        }

        // Scalar BMP + surrogate pair path
        const unit = std.mem.readInt(u16, src_bytes[si * 2 ..][0..2], .little);
        if (unit < 0x80) {
            if (di + 1 > dst.len) return error.OutputBufferTooSmall;
            dst[di] = @intCast(unit);
            di += 1;
            si += 1;
            stats.scalar_codepoints += 1;
        } else if (unit < 0x800) {
            if (di + 2 > dst.len) return error.OutputBufferTooSmall;
            dst[di] = @intCast(0xC0 | (unit >> 6));
            dst[di + 1] = @intCast(0x80 | (unit & 0x3F));
            di += 2;
            si += 1;
            stats.scalar_codepoints += 1;
        } else if (unit >= 0xD800 and unit <= 0xDBFF) {
            if (si + 1 >= n_units) return error.UnpairedHighSurrogate;
            const low = std.mem.readInt(u16, src_bytes[(si + 1) * 2 ..][0..2], .little);
            if (low < 0xDC00 or low > 0xDFFF) return error.UnpairedHighSurrogate;
            if (di + 4 > dst.len) return error.OutputBufferTooSmall;

            const cp: u21 = 0x10000 + ((@as(u21, unit - 0xD800) << 10) | @as(u21, low - 0xDC00));
            dst[di] = @intCast(0xF0 | (cp >> 18));
            dst[di + 1] = @intCast(0x80 | ((cp >> 12) & 0x3F));
            dst[di + 2] = @intCast(0x80 | ((cp >> 6) & 0x3F));
            dst[di + 3] = @intCast(0x80 | (cp & 0x3F));
            di += 4;
            si += 2;
            stats.surrogate_pairs += 1;
        } else if (unit >= 0xDC00 and unit <= 0xDFFF) {
            return error.UnpairedLowSurrogate;
        } else {
            if (di + 3 > dst.len) return error.OutputBufferTooSmall;
            dst[di] = @intCast(0xE0 | (unit >> 12));
            dst[di + 1] = @intCast(0x80 | ((unit >> 6) & 0x3F));
            dst[di + 2] = @intCast(0x80 | (unit & 0x3F));
            di += 3;
            si += 1;
            stats.scalar_codepoints += 1;
        }
    }

    stats.bytes_written = di;
    return stats;
}
