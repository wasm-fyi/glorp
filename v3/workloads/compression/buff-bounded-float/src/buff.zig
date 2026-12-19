const std = @import("std");

pub const BuffError = error{
    BufferTooSmall,
    PrecisionExceeded,
    InvalidColumn,
};

pub const BuffHeader = struct {
    count: u32,
    decimal_digits: u8,
    frac_bits: u8,
    total_bits: u8,
    byte_cols: u8,
    rem_bits: u8,
    base_val: f64,
};

pub const EncodedColumn = struct {
    header: BuffHeader,
    // Byte-sliced columns from MSB to LSB (up to 8 byte columns)
    byte_col_slices: [8][]u8,
    // Packed sub-byte tail bits (if rem_bits > 0)
    tail_bits: []u8,
    total_compressed_bytes: usize,
};

/// Compute minimum fractional binary bits needed so step 2^(-fb) <= 0.5 * 10^(-d)
/// ensuring rounding error |x - x_hat| <= 0.5 * 2^(-fb) <= 10^(-d).
pub fn fracBitsForDecimals(decimals: u8) u8 {
    return switch (decimals) {
        0 => 1,
        1 => 4,
        2 => 7,
        3 => 10,
        4 => 14,
        5 => 17,
        6 => 20,
        7 => 24,
        else => 27,
    };
}

pub fn compressColumn(
    alloc: std.mem.Allocator,
    values: []const f64,
    decimals: u8,
) !EncodedColumn {
    if (values.len == 0) return BuffError.InvalidColumn;

    var min_v: f64 = values[0];
    var max_v: f64 = values[0];
    for (values[1..]) |v| {
        if (v < min_v) min_v = v;
        if (v > max_v) max_v = v;
    }

    const fb = fracBitsForDecimals(decimals);
    const scale: f64 = @floatFromInt(@as(u64, 1) << @intCast(fb));

    // Align base downward to integer grid at 2^-fb boundary
    const base_val = @floor(min_v * scale) / scale;
    const max_scaled_f = @round((max_v - base_val) * scale);
    const max_q: u64 = if (max_scaled_f <= 0.0) 0 else @intFromFloat(max_scaled_f);

    const total_bits: u8 = if (max_q == 0) 1 else @intCast(64 - @clz(max_q));
    const byte_cols: u8 = total_bits / 8;
    const rem_bits: u8 = total_bits % 8;

    var col = EncodedColumn{
        .header = .{
            .count = @intCast(values.len),
            .decimal_digits = decimals,
            .frac_bits = fb,
            .total_bits = total_bits,
            .byte_cols = byte_cols,
            .rem_bits = rem_bits,
            .base_val = base_val,
        },
        .byte_col_slices = undefined,
        .tail_bits = &.{},
        .total_compressed_bytes = @sizeOf(BuffHeader),
    };

    for (0..byte_cols) |c| {
        col.byte_col_slices[c] = try alloc.alloc(u8, values.len);
        col.total_compressed_bytes += values.len;
    }

    const tail_bytes = if (rem_bits > 0) (values.len * @as(usize, rem_bits) + 7) / 8 else 0;
    if (tail_bytes > 0) {
        col.tail_bits = try alloc.alloc(u8, tail_bytes);
        @memset(col.tail_bits, 0);
        col.total_compressed_bytes += tail_bytes;
    }

    var bit_pos: usize = 0;
    for (values, 0..) |v, idx| {
        const qf = @round((v - base_val) * scale);
        const q: u64 = if (qf <= 0.0) 0 else @intFromFloat(qf);

        // Slice MSB-first byte columns
        var b: usize = 0;
        while (b < byte_cols) : (b += 1) {
            const shift: u6 = @intCast(total_bits - @as(u8, @intCast((b + 1) * 8)));
            col.byte_col_slices[b][idx] = @intCast((q >> shift) & 0xFF);
        }

        // Pack remaining LSB tail bits
        if (rem_bits > 0) {
            const mask: u64 = (@as(u64, 1) << @intCast(rem_bits)) - 1;
            const rem_val: u64 = q & mask;
            var k: u8 = 0;
            while (k < rem_bits) : (k += 1) {
                const bit: u8 = @intCast((rem_val >> @intCast(rem_bits - 1 - k)) & 1);
                if (bit != 0) {
                    col.tail_bits[bit_pos >> 3] |= @as(u8, 1) << @intCast(7 - (bit_pos & 7));
                }
                bit_pos += 1;
            }
        }
    }

    return col;
}

pub fn decompressColumn(col: *const EncodedColumn, out: []f64) !void {
    const n: usize = col.header.count;
    if (out.len < n) return BuffError.BufferTooSmall;

    const scale: f64 = @floatFromInt(@as(u64, 1) << @intCast(col.header.frac_bits));
    const total_bits = col.header.total_bits;
    const byte_cols = col.header.byte_cols;
    const rem_bits = col.header.rem_bits;

    var bit_pos: usize = 0;
    for (0..n) |idx| {
        var q: u64 = 0;
        var b: usize = 0;
        while (b < byte_cols) : (b += 1) {
            const shift: u6 = @intCast(total_bits - @as(u8, @intCast((b + 1) * 8)));
            q |= @as(u64, col.byte_col_slices[b][idx]) << shift;
        }
        if (rem_bits > 0) {
            var rem_val: u64 = 0;
            var k: u8 = 0;
            while (k < rem_bits) : (k += 1) {
                const byte = col.tail_bits[bit_pos >> 3];
                const bit: u64 = (byte >> @intCast(7 - (bit_pos & 7))) & 1;
                rem_val = (rem_val << 1) | bit;
                bit_pos += 1;
            }
            q |= rem_val;
        }
        out[idx] = col.header.base_val + (@as(f64, @floatFromInt(q)) / scale);
    }
}

/// BUFF range-predicate count using MSB byte-column pushdown (skips lower columns when decided!)
pub fn countGreaterThanPushdown(col: *const EncodedColumn, threshold: f64) u64 {
    const n: usize = col.header.count;
    if (col.header.byte_cols == 0) {
        // Fall back to bit-packed tail when value fits in < 8 bits
        const scale: f64 = @floatFromInt(@as(u64, 1) << @intCast(col.header.frac_bits));
        const q_thresh_f = @floor((threshold - col.header.base_val) * scale);
        if (q_thresh_f < 0.0) return n;
        const q_thresh: u64 = @intFromFloat(q_thresh_f);
        var hits: u64 = 0;
        var bit_pos: usize = 0;
        for (0..n) |_| {
            var rem_val: u64 = 0;
            for (0..col.header.rem_bits) |_| {
                const byte = col.tail_bits[bit_pos >> 3];
                const bit: u64 = (byte >> @intCast(7 - (bit_pos & 7))) & 1;
                rem_val = (rem_val << 1) | bit;
                bit_pos += 1;
            }
            if (rem_val > q_thresh) hits += 1;
        }
        return hits;
    }

    const scale: f64 = @floatFromInt(@as(u64, 1) << @intCast(col.header.frac_bits));
    const q_thresh_f = @floor((threshold - col.header.base_val) * scale);
    if (q_thresh_f < 0.0) return n;
    const q_thresh: u64 = @intFromFloat(q_thresh_f);

    const msb_shift: u6 = @intCast(col.header.total_bits - 8);
    const thresh_msb_u64 = q_thresh >> msb_shift;
    if (thresh_msb_u64 > 255) return 0;
    const thresh_msb: u8 = @intCast(thresh_msb_u64);

    const msb_col = col.byte_col_slices[0];
    var hits: u64 = 0;
    for (0..n) |idx| {
        const b0 = msb_col[idx];
        if (b0 > thresh_msb) {
            hits += 1;
        } else if (b0 == thresh_msb) {
            // Reconstruct remaining bits only for boundary candidates
            var q: u64 = @as(u64, b0) << msb_shift;
            var b: usize = 1;
            while (b < col.header.byte_cols) : (b += 1) {
                const shift: u6 = @intCast(col.header.total_bits - @as(u8, @intCast((b + 1) * 8)));
                q |= @as(u64, col.byte_col_slices[b][idx]) << shift;
            }
            if (col.header.rem_bits > 0) {
                var rem_val: u64 = 0;
                const start_bit = idx * @as(usize, col.header.rem_bits);
                for (0..col.header.rem_bits) |k| {
                    const bp = start_bit + k;
                    const byte = col.tail_bits[bp >> 3];
                    const bit: u64 = (byte >> @intCast(7 - (bp & 7))) & 1;
                    rem_val = (rem_val << 1) | bit;
                }
                q |= rem_val;
            }
            if (q > q_thresh) hits += 1;
        }
    }
    return hits;
}
