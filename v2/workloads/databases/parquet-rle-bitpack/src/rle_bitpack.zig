const std = @import("std");

pub const Vec4u = @Vector(4, u32);

pub fn writeUleb128(out: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, val: u32) !void {
    var v = val;
    while (v >= 0x80) {
        try out.append(allocator, @intCast((v & 0x7F) | 0x80));
        v >>= 7;
    }
    try out.append(allocator, @intCast(v));
}

pub fn readUleb128(data: []const u8, pos: *usize) u32 {
    var res: u32 = 0;
    var shift: u5 = 0;
    while (pos.* < data.len) {
        const b = data[pos.*];
        pos.* += 1;
        res |= @as(u32, b & 0x7F) << shift;
        if ((b & 0x80) == 0) break;
        shift +|= 7;
    }
    return res;
}

/// Apache Parquet Hybrid RLE / Bit-Packing encoder.
/// Emits ULEB128 headers:
///   (count << 1) | 0 => RLE run of `count` repeated values (little-endian ceil(bw/8) bytes)
///   (groups << 1) | 1 => Bit-packed run of `groups * 8` values (LSB-first)
pub fn encodeHybrid(
    allocator: std.mem.Allocator,
    vals: []const u32,
    bit_width: u6,
) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    if (bit_width == 0) {
        return out.toOwnedSlice(allocator);
    }

    const bw: usize = @intCast(bit_width);
    const byte_width: usize = (bw + 7) >> 3;
    var i: usize = 0;

    while (i < vals.len) {
        // Detect RLE run of >= 8 identical values
        const v0 = vals[i];
        var run: usize = 1;
        while (i + run < vals.len and vals[i + run] == v0) {
            run += 1;
        }
        if (run >= 8) {
            try writeUleb128(&out, allocator, @intCast(run << 1));
            var tmp = v0;
            for (0..byte_width) |_| {
                try out.append(allocator, @intCast(tmp & 0xFF));
                tmp >>= 8;
            }
            i += run;
            continue;
        }

        // Bit-packed run in groups of 8 values
        const start = i;
        var groups: usize = 0;
        while (i < vals.len and groups < 63) {
            // Check if a long RLE run (>= 16) starts here
            if (i + 16 <= vals.len) {
                const rv = vals[i];
                var rlen: usize = 1;
                while (rlen < 16 and vals[i + rlen] == rv) : (rlen += 1) {}
                if (rlen >= 16) break;
            }
            groups += 1;
            i += 8;
        }
        if (i > vals.len) i = vals.len;

        try writeUleb128(&out, allocator, @intCast((groups << 1) | 1));
        var cur_byte: u32 = 0;
        var cur_bits: u5 = 0;
        const total_slots = groups * 8;
        for (0..total_slots) |k| {
            const val: u32 = if (start + k < vals.len) vals[start + k] else 0;
            var rem: u6 = bit_width;
            var v = val;
            while (rem > 0) {
                const space: u5 = @intCast(8 - @as(u6, cur_bits));
                const take: u5 = if (rem < space) @intCast(rem) else space;
                const mask: u32 = (@as(u32, 1) << take) - 1;
                cur_byte |= (v & mask) << cur_bits;
                cur_bits += take;
                v >>= take;
                rem -= take;
                if (cur_bits == 8) {
                    try out.append(allocator, @intCast(cur_byte & 0xFF));
                    cur_byte = 0;
                    cur_bits = 0;
                }
            }
        }
        if (cur_bits > 0) {
            try out.append(allocator, @intCast(cur_byte & 0xFF));
        }
    }

    return out.toOwnedSlice(allocator);
}

/// Unpack 8 bit-packed values using SIMD128 (two 4-lane vector writes) when bw <= 32.
inline fn unpackGroup8Simd(
    src: []const u8,
    pos: usize,
    bit_width: u6,
    dst: []u32,
    out_idx: usize,
    max_out: usize,
) usize {
    const bw: usize = @intCast(bit_width);
    const mask: u64 = if (bit_width == 32) 0xFFFF_FFFF else (@as(u64, 1) << bit_width) - 1;

    var buf: [8]u32 = @splat(0);
    var bit_pos: usize = 0;
    for (0..8) |k| {
        const byte_idx = pos + (bit_pos >> 3);
        const bit_off: u6 = @intCast(bit_pos & 7);
        var word: u64 = 0;
        const avail = @min(8, src.len - byte_idx);
        for (0..avail) |b| {
            word |= @as(u64, src[byte_idx + b]) << @intCast(b * 8);
        }
        buf[k] = @intCast((word >> bit_off) & mask);
        bit_pos += bw;
    }

    if (out_idx + 8 <= max_out) {
        const v0: Vec4u = buf[0..4].*;
        const v1: Vec4u = buf[4..8].*;
        dst[out_idx..][0..4].* = v0;
        dst[out_idx + 4 ..][0..4].* = v1;
    } else {
        const rem = max_out - out_idx;
        for (0..rem) |k| {
            dst[out_idx + k] = buf[k];
        }
    }
    return pos + bw; // 8 * bw bits = bw bytes!
}

/// Apache Parquet Hybrid RLE / Bit-Packing decoder into `out[0..num_values]`.
pub fn decodeHybrid(
    data: []const u8,
    bit_width: u6,
    num_values: usize,
    out: []u32,
) usize {
    if (bit_width == 0) {
        const z: Vec4u = @splat(0);
        var i: usize = 0;
        while (i + 4 <= num_values) : (i += 4) {
            out[i..][0..4].* = z;
        }
        while (i < num_values) : (i += 1) {
            out[i] = 0;
        }
        return 0;
    }

    const byte_width: usize = (@as(usize, bit_width) + 7) >> 3;
    var pos: usize = 0;
    var out_idx: usize = 0;

    while (pos < data.len and out_idx < num_values) {
        const header = readUleb128(data, &pos);
        if ((header & 1) == 0) {
            const count: usize = @intCast(header >> 1);
            var val: u32 = 0;
            for (0..byte_width) |b| {
                if (pos < data.len) {
                    val |= @as(u32, data[pos]) << @intCast(b * 8);
                    pos += 1;
                }
            }
            const end_idx = @min(num_values, out_idx + count);
            const v_splat: Vec4u = @splat(val);
            while (out_idx + 4 <= end_idx) : (out_idx += 4) {
                out[out_idx..][0..4].* = v_splat;
            }
            while (out_idx < end_idx) : (out_idx += 1) {
                out[out_idx] = val;
            }
        } else {
            const groups: usize = @intCast(header >> 1);
            for (0..groups) |_| {
                if (out_idx >= num_values) {
                    pos += @intCast(bit_width);
                    continue;
                }
                pos = unpackGroup8Simd(data, pos, bit_width, out, out_idx, num_values);
                out_idx = @min(num_values, out_idx + 8);
            }
        }
    }
    return pos;
}
