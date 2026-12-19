const std = @import("std");

pub const kTopValue: u32 = 1 << 24;
pub const kNumBitModelTotalBits: u5 = 11;
pub const kBitModelTotal: u32 = 1 << kNumBitModelTotalBits;
pub const kNumMoveBits: u5 = 5;
pub const kBitPriceShiftBits: u5 = 4;
pub const kInitProb: u16 = @intCast(kBitModelTotal >> 1);

/// Precomputed LZMA probability-to-bit-price lookup table (128 entries for prob >> 4).
/// Maps quantized probability p = (i + 0.5) / 128 to -log2(p) * 16 (Q4 bit cost).
pub const ProbPrices: [kBitModelTotal >> kBitPriceShiftBits]u32 = blk: {
    var table: [kBitModelTotal >> kBitPriceShiftBits]u32 = undefined;
    const denom: f64 = @floatFromInt(table.len);
    var i: usize = 0;
    while (i < table.len) : (i += 1) {
        const p: f64 = (@as(f64, @floatFromInt(i)) + 0.5) / denom;
        const bits: f64 = -@log2(p) * @as(f64, @floatFromInt(@as(u32, 1) << kBitPriceShiftBits));
        const q: u32 = @intFromFloat(@round(bits));
        table[i] = if (q == 0) 1 else q;
    }
    break :blk table;
};

pub inline fn getBitPrice(prob: u16, bit: u1) u32 {
    const idx: usize = if (bit == 0)
        @as(usize, prob) >> kBitPriceShiftBits
    else
        @as(usize, kBitModelTotal - @as(u32, prob)) >> kBitPriceShiftBits;
    return ProbPrices[@min(idx, ProbPrices.len - 1)];
}

pub inline fn getBitPrice0(prob: u16) u32 {
    return ProbPrices[@min(@as(usize, prob) >> kBitPriceShiftBits, ProbPrices.len - 1)];
}

pub inline fn getBitPrice1(prob: u16) u32 {
    return ProbPrices[@min(@as(usize, kBitModelTotal - @as(u32, prob)) >> kBitPriceShiftBits, ProbPrices.len - 1)];
}

pub const RangeEncoder = struct {
    out: []u8,
    pos: usize,
    low: u64,
    range: u32,
    cache: u8,
    cache_size: u64,
    overflow: bool,

    pub fn init(out: []u8) RangeEncoder {
        return .{
            .out = out,
            .pos = 0,
            .low = 0,
            .range = 0xFFFF_FFFF,
            .cache = 0,
            .cache_size = 1,
            .overflow = false,
        };
    }

    inline fn writeByte(self: *RangeEncoder, b: u8) void {
        if (self.pos < self.out.len) {
            @branchHint(.likely);
            self.out[self.pos] = b;
            self.pos += 1;
        } else {
            @branchHint(.unlikely);
            self.overflow = true;
        }
    }

    fn shiftLow(self: *RangeEncoder) void {
        const low_hi: u32 = @intCast(self.low >> 32);
        if (low_hi != 0 or self.low < 0xFF00_0000) {
            @branchHint(.likely);
            var temp: u8 = self.cache;
            while (true) {
                self.writeByte(temp +% @as(u8, @truncate(low_hi)));
                temp = 0xFF;
                self.cache_size -= 1;
                if (self.cache_size == 0) break;
            }
            self.cache = @truncate(self.low >> 24);
        }
        self.cache_size += 1;
        self.low = (@as(u64, @as(u32, @truncate(self.low))) << 8) & 0xFFFF_FFFF;
    }

    pub inline fn encodeBit(self: *RangeEncoder, prob: *u16, bit: u1) void {
        const p: u32 = prob.*;
        const bound: u32 = (self.range >> kNumBitModelTotalBits) * p;
        if (bit == 0) {
            self.range = bound;
            prob.* = @intCast(p + ((kBitModelTotal - p) >> kNumMoveBits));
        } else {
            self.low += bound;
            self.range -= bound;
            prob.* = @intCast(p - (p >> kNumMoveBits));
        }
        if (self.range < kTopValue) {
            @branchHint(.unlikely);
            self.range <<= 8;
            self.shiftLow();
        }
    }

    pub fn encodeBitTree(self: *RangeEncoder, probs: []u16, num_bits: u5, symbol: u32) void {
        var m: usize = 1;
        var bit_index: u5 = num_bits;
        while (bit_index > 0) {
            bit_index -= 1;
            const bit: u1 = @truncate(symbol >> bit_index);
            self.encodeBit(&probs[m], bit);
            m = (m << 1) | @as(usize, bit);
        }
    }

    pub fn encodeReverseBitTree(self: *RangeEncoder, probs: []u16, num_bits: u5, symbol: u32) void {
        var m: usize = 1;
        var sym: u32 = symbol;
        var i: u5 = 0;
        while (i < num_bits) : (i += 1) {
            const bit: u1 = @truncate(sym & 1);
            self.encodeBit(&probs[m], bit);
            m = (m << 1) | @as(usize, bit);
            sym >>= 1;
        }
    }

    pub fn encodeDirectBits(self: *RangeEncoder, value: u32, num_bits: u5) void {
        var i: u5 = num_bits;
        while (i > 0) {
            i -= 1;
            self.range >>= 1;
            if (((value >> i) & 1) != 0) {
                self.low += self.range;
            }
            if (self.range < kTopValue) {
                @branchHint(.unlikely);
                self.range <<= 8;
                self.shiftLow();
            }
        }
    }

    pub fn flush(self: *RangeEncoder) void {
        var i: usize = 0;
        while (i < 5) : (i += 1) {
            self.shiftLow();
        }
    }
};

pub const RangeDecoder = struct {
    in: []const u8,
    pos: usize,
    range: u32,
    code: u32,
    corrupt: bool,

    pub fn init(in: []const u8) RangeDecoder {
        var dec = RangeDecoder{
            .in = in,
            .pos = 0,
            .range = 0xFFFF_FFFF,
            .code = 0,
            .corrupt = false,
        };
        if (in.len < 5 or in[0] != 0) {
            dec.corrupt = true;
            return dec;
        }
        dec.pos = 1;
        var i: usize = 0;
        while (i < 4) : (i += 1) {
            dec.code = (dec.code << 8) | @as(u32, dec.readByte());
        }
        return dec;
    }

    inline fn readByte(self: *RangeDecoder) u8 {
        if (self.pos < self.in.len) {
            @branchHint(.likely);
            const b = self.in[self.pos];
            self.pos += 1;
            return b;
        } else {
            @branchHint(.unlikely);
            return 0;
        }
    }

    inline fn normalize(self: *RangeDecoder) void {
        if (self.range < kTopValue) {
            @branchHint(.unlikely);
            self.range <<= 8;
            self.code = (self.code << 8) | @as(u32, self.readByte());
        }
    }

    pub inline fn decodeBit(self: *RangeDecoder, prob: *u16) u1 {
        const p: u32 = prob.*;
        const bound: u32 = (self.range >> kNumBitModelTotalBits) * p;
        if (self.code < bound) {
            self.range = bound;
            prob.* = @intCast(p + ((kBitModelTotal - p) >> kNumMoveBits));
            self.normalize();
            return 0;
        } else {
            self.range -= bound;
            self.code -= bound;
            prob.* = @intCast(p - (p >> kNumMoveBits));
            self.normalize();
            return 1;
        }
    }

    pub fn decodeBitTree(self: *RangeDecoder, probs: []u16, num_bits: u5) u32 {
        var m: usize = 1;
        var i: u5 = 0;
        while (i < num_bits) : (i += 1) {
            const bit = self.decodeBit(&probs[m]);
            m = (m << 1) | @as(usize, bit);
        }
        return @intCast(m - (@as(usize, 1) << num_bits));
    }

    pub fn decodeReverseBitTree(self: *RangeDecoder, probs: []u16, num_bits: u5) u32 {
        var m: usize = 1;
        var symbol: u32 = 0;
        var i: u5 = 0;
        while (i < num_bits) : (i += 1) {
            const bit = self.decodeBit(&probs[m]);
            m = (m << 1) | @as(usize, bit);
            symbol |= @as(u32, bit) << i;
        }
        return symbol;
    }

    pub fn decodeDirectBits(self: *RangeDecoder, num_bits: u5) u32 {
        var res: u32 = 0;
        var i: u5 = 0;
        while (i < num_bits) : (i += 1) {
            self.range >>= 1;
            const t: u32 = (self.code -% self.range) >> 31;
            self.code -%= self.range & (t -% 1);
            res = (res << 1) | (1 - t);
            self.normalize();
        }
        return res;
    }

    pub fn isFinished(self: *const RangeDecoder) bool {
        return !self.corrupt and self.code == 0;
    }
};
