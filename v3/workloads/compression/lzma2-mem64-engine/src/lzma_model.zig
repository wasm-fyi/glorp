const std = @import("std");
const rc = @import("range_coder.zig");
const bt4 = @import("bt4.zig");

pub const kNumStates: usize = 12;
pub const kNumPosStatesMax: usize = 16;
pub const kNumLenToPosStates: usize = 4;
pub const kMatchMinLen: u32 = 2;
pub const kMatchMaxLen: u32 = 273;
pub const kStartPosModelIndex: u32 = 4;
pub const kEndPosModelIndex: u32 = 14;
pub const kNumFullDistances: usize = 128;
pub const kAlignBits: u5 = 4;
pub const kAlignTableSize: usize = 1 << kAlignBits;
pub const kMaxLcLp: usize = 4;
pub const kMaxLitSubcoders: usize = 1 << kMaxLcLp; // up to lc+lp <= 4

pub const LzmaProps = struct {
    lc: u3, // 0..8 (we constrain lc+lp <= 4)
    lp: u3, // 0..4
    pb: u3, // 0..4

    pub fn encodeByte(self: LzmaProps) u8 {
        return (@as(u8, self.pb) * 5 + @as(u8, self.lp)) * 9 + @as(u8, self.lc);
    }

    pub fn decodeByte(b: u8) ?LzmaProps {
        if (b >= 9 * 5 * 5) return null;
        const lc: u3 = @intCast(b % 9);
        const rem = b / 9;
        const lp: u3 = @intCast(rem % 5);
        const pb: u3 = @intCast(rem / 5);
        if (@as(usize, lc) + @as(usize, lp) > kMaxLcLp) return null;
        return .{ .lc = lc, .lp = lp, .pb = pb };
    }
};

pub inline fn stateUpdateLiteral(state: u8) u8 {
    if (state < 4) return 0;
    if (state < 10) return state - 3;
    return state - 6;
}

pub inline fn stateUpdateMatch(state: u8) u8 {
    return if (state < 7) 7 else 10;
}

pub inline fn stateUpdateRep(state: u8) u8 {
    return if (state < 7) 8 else 11;
}

pub inline fn stateUpdateShortRep(state: u8) u8 {
    return if (state < 7) 9 else 11;
}

pub inline fn getLenToPosState(len: u32) usize {
    const l = len - kMatchMinLen;
    return if (l < kNumLenToPosStates) @intCast(l) else kNumLenToPosStates - 1;
}

pub inline fn getPosSlot(dist: u32) u32 {
    if (dist < 4) return dist;
    const msb: u5 = @intCast(31 - @clz(dist));
    return (@as(u32, msb) << 1) + ((dist >> (msb - 1)) & 1);
}

pub const LenCoder = struct {
    choice: u16,
    choice2: u16,
    low: [kNumPosStatesMax][8]u16,
    mid: [kNumPosStatesMax][8]u16,
    high: [256]u16,

    pub fn reset(self: *LenCoder) void {
        self.choice = rc.kInitProb;
        self.choice2 = rc.kInitProb;
        for (&self.low) |*row| @memset(row, rc.kInitProb);
        for (&self.mid) |*row| @memset(row, rc.kInitProb);
        @memset(&self.high, rc.kInitProb);
    }

    pub fn encode(self: *LenCoder, enc: *rc.RangeEncoder, len_minus_2: u32, pos_state: usize) void {
        if (len_minus_2 < 8) {
            enc.encodeBit(&self.choice, 0);
            enc.encodeBitTree(&self.low[pos_state], 3, len_minus_2);
        } else {
            enc.encodeBit(&self.choice, 1);
            if (len_minus_2 < 16) {
                enc.encodeBit(&self.choice2, 0);
                enc.encodeBitTree(&self.mid[pos_state], 3, len_minus_2 - 8);
            } else {
                enc.encodeBit(&self.choice2, 1);
                enc.encodeBitTree(&self.high, 8, len_minus_2 - 16);
            }
        }
    }

    pub fn decode(self: *LenCoder, dec: *rc.RangeDecoder, pos_state: usize) u32 {
        if (dec.decodeBit(&self.choice) == 0) {
            return dec.decodeBitTree(&self.low[pos_state], 3);
        }
        if (dec.decodeBit(&self.choice2) == 0) {
            return 8 + dec.decodeBitTree(&self.mid[pos_state], 3);
        }
        return 16 + dec.decodeBitTree(&self.high, 8);
    }

    pub fn getPrice(self: *const LenCoder, len_minus_2: u32, pos_state: usize) u32 {
        if (len_minus_2 < 8) {
            return rc.getBitPrice0(self.choice) + bitTreePrice(&self.low[pos_state], 3, len_minus_2);
        }
        var price = rc.getBitPrice1(self.choice);
        if (len_minus_2 < 16) {
            price += rc.getBitPrice0(self.choice2) + bitTreePrice(&self.mid[pos_state], 3, len_minus_2 - 8);
        } else {
            price += rc.getBitPrice1(self.choice2) + bitTreePrice(&self.high, 8, len_minus_2 - 16);
        }
        return price;
    }
};

fn bitTreePrice(probs: []const u16, num_bits: u5, symbol: u32) u32 {
    var price: u32 = 0;
    var m: usize = 1;
    var bit_index: u5 = num_bits;
    while (bit_index > 0) {
        bit_index -= 1;
        const bit: u1 = @truncate(symbol >> bit_index);
        price += rc.getBitPrice(probs[m], bit);
        m = (m << 1) | @as(usize, bit);
    }
    return price;
}

fn reverseBitTreePrice(probs: []const u16, num_bits: u5, symbol: u32) u32 {
    var price: u32 = 0;
    var m: usize = 1;
    var sym: u32 = symbol;
    var i: u5 = 0;
    while (i < num_bits) : (i += 1) {
        const bit: u1 = @truncate(sym & 1);
        price += rc.getBitPrice(probs[m], bit);
        m = (m << 1) | @as(usize, bit);
        sym >>= 1;
    }
    return price;
}

pub const LzmaStats = struct {
    literals: u64 = 0,
    matches: u64 = 0,
    reps: u64 = 0,
    short_reps: u64 = 0,
};

pub const LzmaState = struct {
    props: LzmaProps,
    state: u8,
    reps: [4]u32,

    is_match: [kNumStates][kNumPosStatesMax]u16,
    is_rep: [kNumStates]u16,
    is_rep_g0: [kNumStates]u16,
    is_rep_g1: [kNumStates]u16,
    is_rep_g2: [kNumStates]u16,
    is_rep0_long: [kNumStates][kNumPosStatesMax]u16,

    pos_slot: [kNumLenToPosStates][64]u16,
    dist_special: [kNumFullDistances - kEndPosModelIndex + 1]u16, // 115 entries
    dist_align: [kAlignTableSize]u16,

    match_len: LenCoder,
    rep_len: LenCoder,

    // Literal probabilities: up to 16 subcoders * 0x300 probs each
    lit_probs: [kMaxLitSubcoders][0x300]u16,

    pub fn resetState(self: *LzmaState) void {
        self.state = 0;
        self.reps = .{ 0, 0, 0, 0 };
        for (&self.is_match) |*row| @memset(row, rc.kInitProb);
        @memset(&self.is_rep, rc.kInitProb);
        @memset(&self.is_rep_g0, rc.kInitProb);
        @memset(&self.is_rep_g1, rc.kInitProb);
        @memset(&self.is_rep_g2, rc.kInitProb);
        for (&self.is_rep0_long) |*row| @memset(row, rc.kInitProb);
        for (&self.pos_slot) |*row| @memset(row, rc.kInitProb);
        @memset(&self.dist_special, rc.kInitProb);
        @memset(&self.dist_align, rc.kInitProb);
        self.match_len.reset();
        self.rep_len.reset();
        for (&self.lit_probs) |*sub| @memset(sub, rc.kInitProb);
    }

    pub fn setProps(self: *LzmaState, props: LzmaProps) void {
        self.props = props;
    }

    inline fn litSubcoderIndex(self: *const LzmaState, pos: usize, prev_byte: u8) usize {
        const lp_mask: usize = (@as(usize, 1) << self.props.lp) - 1;
        const hi: usize = (pos & lp_mask) << self.props.lc;
        const lo: usize = @as(usize, prev_byte) >> @intCast(8 - @as(u4, self.props.lc));
        return hi + lo;
    }

    fn encodeLiteral(self: *LzmaState, enc: *rc.RangeEncoder, pos: usize, prev_byte: u8, cur_byte: u8, match_byte: u8) void {
        const probs = &self.lit_probs[self.litSubcoderIndex(pos, prev_byte)];
        var symbol: u32 = @as(u32, cur_byte) | 0x100;
        if (self.state >= 7) {
            var mb: u32 = match_byte;
            while (symbol < 0x10000) {
                mb <<= 1;
                const match_bit: usize = (mb & 0x100);
                const bit: u1 = @truncate((symbol >> 7) & 1);
                const ctx: usize = 0x100 + match_bit + (symbol >> 8);
                enc.encodeBit(&probs[ctx], bit);
                symbol <<= 1;
                if (((match_bit >> 8) ^ @as(usize, bit)) != 0) break;
            }
        }
        while (symbol < 0x10000) {
            const bit: u1 = @truncate((symbol >> 7) & 1);
            enc.encodeBit(&probs[symbol >> 8], bit);
            symbol <<= 1;
        }
    }

    fn decodeLiteral(self: *LzmaState, dec: *rc.RangeDecoder, pos: usize, prev_byte: u8, match_byte: u8) u8 {
        const probs = &self.lit_probs[self.litSubcoderIndex(pos, prev_byte)];
        var symbol: usize = 1;
        if (self.state >= 7) {
            var mb: usize = match_byte;
            while (symbol < 0x100) {
                const match_bit: usize = (mb >> 7) & 1;
                mb <<= 1;
                const bit = dec.decodeBit(&probs[((1 + match_bit) << 8) + symbol]);
                symbol = (symbol << 1) | @as(usize, bit);
                if (match_bit != @as(usize, bit)) break;
            }
        }
        while (symbol < 0x100) {
            const bit = dec.decodeBit(&probs[symbol]);
            symbol = (symbol << 1) | @as(usize, bit);
        }
        return @truncate(symbol);
    }

    fn getLiteralPrice(self: *const LzmaState, pos: usize, prev_byte: u8, cur_byte: u8, match_byte: u8) u32 {
        const probs = &self.lit_probs[self.litSubcoderIndex(pos, prev_byte)];
        var price: u32 = 0;
        var symbol: u32 = @as(u32, cur_byte) | 0x100;
        if (self.state >= 7) {
            var mb: u32 = match_byte;
            while (symbol < 0x10000) {
                mb <<= 1;
                const match_bit: usize = (mb & 0x100);
                const bit: u1 = @truncate((symbol >> 7) & 1);
                price += rc.getBitPrice(probs[0x100 + match_bit + (symbol >> 8)], bit);
                symbol <<= 1;
                if (((match_bit >> 8) ^ @as(usize, bit)) != 0) break;
            }
        }
        while (symbol < 0x10000) {
            const bit: u1 = @truncate((symbol >> 7) & 1);
            price += rc.getBitPrice(probs[symbol >> 8], bit);
            symbol <<= 1;
        }
        return price;
    }

    fn encodeDistance(self: *LzmaState, enc: *rc.RangeEncoder, dist: u32, len: u32) void {
        const len_state = getLenToPosState(len);
        const slot = getPosSlot(dist);
        enc.encodeBitTree(&self.pos_slot[len_state], 6, slot);
        if (slot >= kStartPosModelIndex) {
            const footer_bits: u5 = @intCast((slot >> 1) - 1);
            const base: u32 = (2 | (slot & 1)) << footer_bits;
            const pos_reduced: u32 = dist - base;
            if (slot < kEndPosModelIndex) {
                enc.encodeReverseBitTree(self.dist_special[base - slot ..], footer_bits, pos_reduced);
            } else {
                enc.encodeDirectBits(pos_reduced >> kAlignBits, footer_bits - kAlignBits);
                enc.encodeReverseBitTree(&self.dist_align, kAlignBits, pos_reduced & @as(u32, kAlignTableSize - 1));
            }
        }
    }

    fn decodeDistance(self: *LzmaState, dec: *rc.RangeDecoder, len: u32) u32 {
        const len_state = getLenToPosState(len);
        const slot = dec.decodeBitTree(&self.pos_slot[len_state], 6);
        if (slot < kStartPosModelIndex) return slot;
        const footer_bits: u5 = @intCast((slot >> 1) - 1);
        const base: u32 = (2 | (slot & 1)) << footer_bits;
        if (slot < kEndPosModelIndex) {
            return base + dec.decodeReverseBitTree(self.dist_special[base - slot ..], footer_bits);
        }
        const direct = dec.decodeDirectBits(footer_bits - kAlignBits) << kAlignBits;
        const align_bits = dec.decodeReverseBitTree(&self.dist_align, kAlignBits);
        return base + direct + align_bits;
    }

    fn getDistPrice(self: *const LzmaState, dist: u32, len: u32) u32 {
        const len_state = getLenToPosState(len);
        const slot = getPosSlot(dist);
        var price = bitTreePrice(&self.pos_slot[len_state], 6, slot);
        if (slot >= kStartPosModelIndex) {
            const footer_bits: u5 = @intCast((slot >> 1) - 1);
            const base: u32 = (2 | (slot & 1)) << footer_bits;
            const pos_reduced: u32 = dist - base;
            if (slot < kEndPosModelIndex) {
                price += reverseBitTreePrice(self.dist_special[base - slot ..], footer_bits, pos_reduced);
            } else {
                price += (@as(u32, footer_bits - kAlignBits) << rc.kBitPriceShiftBits);
                price += reverseBitTreePrice(&self.dist_align, kAlignBits, pos_reduced & @as(u32, kAlignTableSize - 1));
            }
        }
        return price;
    }

    fn getRepPrice(self: *const LzmaState, rep_idx: usize, len: u32, pos_state: usize) u32 {
        var price: u32 = rc.getBitPrice1(self.is_match[self.state][pos_state]) +
            rc.getBitPrice1(self.is_rep[self.state]);
        if (rep_idx == 0) {
            price += rc.getBitPrice0(self.is_rep_g0[self.state]);
            if (len == 1) {
                return price + rc.getBitPrice0(self.is_rep0_long[self.state][pos_state]);
            }
            price += rc.getBitPrice1(self.is_rep0_long[self.state][pos_state]);
        } else {
            price += rc.getBitPrice1(self.is_rep_g0[self.state]);
            if (rep_idx == 1) {
                price += rc.getBitPrice0(self.is_rep_g1[self.state]);
            } else {
                price += rc.getBitPrice1(self.is_rep_g1[self.state]);
                price += if (rep_idx == 2)
                    rc.getBitPrice0(self.is_rep_g2[self.state])
                else
                    rc.getBitPrice1(self.is_rep_g2[self.state]);
            }
        }
        return price + self.rep_len.getPrice(len - kMatchMinLen, pos_state);
    }

    fn getMatchPrice(self: *const LzmaState, dist: u32, len: u32, pos_state: usize) u32 {
        return rc.getBitPrice1(self.is_match[self.state][pos_state]) +
            rc.getBitPrice0(self.is_rep[self.state]) +
            self.match_len.getPrice(len - kMatchMinLen, pos_state) +
            self.getDistPrice(dist, len);
    }

    const ChoiceKind = enum { literal, short_rep, rep, match };
    const Decision = struct {
        kind: ChoiceKind,
        len: u32,
        dist_or_rep: u32,
        price_per_byte: u32,
    };

    fn evaluateBestAt(
        self: *const LzmaState,
        buf: []const u8,
        cur_off: usize,
        dict_start: usize,
        buf_end: usize,
        matches: []const bt4.Match,
    ) Decision {
        const pos_mask: usize = (@as(usize, 1) << self.props.pb) - 1;
        const pos_state: usize = cur_off & pos_mask;
        const hist_avail: usize = cur_off - dict_start;
        const avail: u32 = @intCast(@min(buf_end - cur_off, kMatchMaxLen));

        const prev_byte: u8 = if (hist_avail > 0) buf[cur_off - 1] else 0;
        const rep0_off: usize = @as(usize, self.reps[0]) + 1;
        const match_byte: u8 = if (hist_avail >= rep0_off) buf[cur_off - rep0_off] else 0;

        // Baseline: literal
        const lit_price = rc.getBitPrice0(self.is_match[self.state][pos_state]) +
            self.getLiteralPrice(cur_off, prev_byte, buf[cur_off], match_byte);
        var best = Decision{
            .kind = .literal,
            .len = 1,
            .dist_or_rep = 0,
            .price_per_byte = lit_price,
        };

        // Check short-rep (rep0, len 1)
        if (hist_avail >= rep0_off and buf[cur_off] == buf[cur_off - rep0_off]) {
            const sr_price = self.getRepPrice(0, 1, pos_state);
            if (sr_price < best.price_per_byte) {
                best = .{ .kind = .short_rep, .len = 1, .dist_or_rep = 0, .price_per_byte = sr_price };
            }
        }

        // Check all 4 repeat distances
        var r: usize = 0;
        while (r < 4) : (r += 1) {
            const d: usize = @as(usize, self.reps[r]) + 1;
            if (d > hist_avail or avail < 2) continue;
            const ref = cur_off - d;
            if (buf[ref] != buf[cur_off] or buf[ref + 1] != buf[cur_off + 1]) continue;
            var rlen: u32 = 2;
            while (rlen < avail and buf[ref + rlen] == buf[cur_off + rlen]) : (rlen += 1) {}
            const r_price = self.getRepPrice(r, rlen, pos_state);
            const ppb = r_price / rlen;
            if (ppb < best.price_per_byte or (ppb == best.price_per_byte and rlen > best.len)) {
                best = .{ .kind = .rep, .len = rlen, .dist_or_rep = @intCast(r), .price_per_byte = ppb };
            }
        }

        // Check BT4 matches
        for (matches) |m| {
            const mlen = @min(m.len, avail);
            if (mlen < kMatchMinLen) continue;
            if (@as(usize, m.dist) + 1 > hist_avail) continue;
            // Filter out 2-byte matches with huge distances
            if (mlen == 2 and m.dist >= 128) continue;
            const m_price = self.getMatchPrice(m.dist, mlen, pos_state);
            const ppb = m_price / mlen;
            if (ppb < best.price_per_byte or (ppb == best.price_per_byte and mlen > best.len)) {
                best = .{ .kind = .match, .len = mlen, .dist_or_rep = m.dist, .price_per_byte = ppb };
            }
        }

        return best;
    }

    /// Encode one LZMA chunk `buf[chunk_start .. chunk_end]` using the BT4 matchfinder
    /// over history `buf[dict_start .. chunk_end]`. Returns compressed length or null on overflow.
    pub fn encodeChunk(
        self: *LzmaState,
        mf: *bt4.Bt4MatchFinder,
        buf: []const u8,
        dict_start: usize,
        chunk_start: usize,
        chunk_end: usize,
        out_buf: []u8,
        stats: *LzmaStats,
    ) ?usize {
        var enc = rc.RangeEncoder.init(out_buf);
        const pos_mask: usize = (@as(usize, 1) << self.props.pb) - 1;

        var cur_off: usize = chunk_start;
        var match_buf: [64]bt4.Match = undefined;
        var next_match_buf: [64]bt4.Match = undefined;

        while (cur_off < chunk_end) {
            const m_count = mf.getMatches(buf, cur_off, chunk_end, &match_buf);
            var dec = self.evaluateBestAt(buf, cur_off, dict_start, chunk_end, match_buf[0..m_count]);

            // 1-step lazy match evaluation: if current choice is a modest match (len < 32),
            // peek one byte ahead to see if emitting a literal yields a strictly better match.
            var peeked = false;
            var next_m_count: usize = 0;
            if ((dec.kind == .match or dec.kind == .rep) and dec.len < 32 and cur_off + 2 < chunk_end) {
                next_m_count = mf.getMatches(buf, cur_off + 1, chunk_end, &next_match_buf);
                peeked = true;
                const next_dec = self.evaluateBestAt(buf, cur_off + 1, dict_start, chunk_end, next_match_buf[0..next_m_count]);
                if ((next_dec.kind == .match or next_dec.kind == .rep) and
                    next_dec.len >= dec.len + 2 and
                    next_dec.price_per_byte + 4 < dec.price_per_byte)
                {
                    dec = .{ .kind = .literal, .len = 1, .dist_or_rep = 0, .price_per_byte = 0 };
                }
            }

            const pos_state: usize = cur_off & pos_mask;
            const hist_avail: usize = cur_off - dict_start;

            switch (dec.kind) {
                .literal => {
                    const prev_byte: u8 = if (hist_avail > 0) buf[cur_off - 1] else 0;
                    const rep0_off: usize = @as(usize, self.reps[0]) + 1;
                    const match_byte: u8 = if (hist_avail >= rep0_off) buf[cur_off - rep0_off] else 0;
                    enc.encodeBit(&self.is_match[self.state][pos_state], 0);
                    self.encodeLiteral(&enc, cur_off, prev_byte, buf[cur_off], match_byte);
                    self.state = stateUpdateLiteral(self.state);
                    stats.literals += 1;
                    cur_off += 1;

                    // If we already called getMatches for cur_off (now current), use next_match_buf right away
                    if (peeked and cur_off < chunk_end) {
                        const dec2 = self.evaluateBestAt(buf, cur_off, dict_start, chunk_end, next_match_buf[0..next_m_count]);
                        self.emitDecision(&enc, mf, buf, dict_start, cur_off, chunk_end, dec2, stats);
                        cur_off += dec2.len;
                    }
                },
                .short_rep => {
                    enc.encodeBit(&self.is_match[self.state][pos_state], 1);
                    enc.encodeBit(&self.is_rep[self.state], 1);
                    enc.encodeBit(&self.is_rep_g0[self.state], 0);
                    enc.encodeBit(&self.is_rep0_long[self.state][pos_state], 0);
                    self.state = stateUpdateShortRep(self.state);
                    stats.short_reps += 1;
                    cur_off += 1;
                    if (peeked and cur_off < chunk_end) {
                        const dec2 = self.evaluateBestAt(buf, cur_off, dict_start, chunk_end, next_match_buf[0..next_m_count]);
                        self.emitDecision(&enc, mf, buf, dict_start, cur_off, chunk_end, dec2, stats);
                        cur_off += dec2.len;
                    }
                },
                .rep => {
                    self.encodeRepSymbol(&enc, dec.dist_or_rep, dec.len, pos_state);
                    stats.reps += 1;
                    const skip_from = cur_off + (if (peeked) @as(usize, 2) else @as(usize, 1));
                    const skip_end = cur_off + dec.len;
                    if (skip_end > skip_from) {
                        mf.skip(buf, skip_from, chunk_end, skip_end - skip_from);
                    }
                    cur_off = skip_end;
                },
                .match => {
                    self.encodeMatchSymbol(&enc, dec.dist_or_rep, dec.len, pos_state);
                    stats.matches += 1;
                    const skip_from = cur_off + (if (peeked) @as(usize, 2) else @as(usize, 1));
                    const skip_end = cur_off + dec.len;
                    if (skip_end > skip_from) {
                        mf.skip(buf, skip_from, chunk_end, skip_end - skip_from);
                    }
                    cur_off = skip_end;
                },
            }

            if (enc.overflow) return null;
        }

        enc.flush();
        if (enc.overflow) return null;
        return enc.pos;
    }

    fn emitDecision(
        self: *LzmaState,
        enc: *rc.RangeEncoder,
        mf: *bt4.Bt4MatchFinder,
        buf: []const u8,
        dict_start: usize,
        cur_off: usize,
        chunk_end: usize,
        dec: Decision,
        stats: *LzmaStats,
    ) void {
        const pos_mask: usize = (@as(usize, 1) << self.props.pb) - 1;
        const pos_state: usize = cur_off & pos_mask;
        const hist_avail: usize = cur_off - dict_start;

        switch (dec.kind) {
            .literal => {
                const prev_byte: u8 = if (hist_avail > 0) buf[cur_off - 1] else 0;
                const rep0_off: usize = @as(usize, self.reps[0]) + 1;
                const match_byte: u8 = if (hist_avail >= rep0_off) buf[cur_off - rep0_off] else 0;
                enc.encodeBit(&self.is_match[self.state][pos_state], 0);
                self.encodeLiteral(enc, cur_off, prev_byte, buf[cur_off], match_byte);
                self.state = stateUpdateLiteral(self.state);
                stats.literals += 1;
            },
            .short_rep => {
                enc.encodeBit(&self.is_match[self.state][pos_state], 1);
                enc.encodeBit(&self.is_rep[self.state], 1);
                enc.encodeBit(&self.is_rep_g0[self.state], 0);
                enc.encodeBit(&self.is_rep0_long[self.state][pos_state], 0);
                self.state = stateUpdateShortRep(self.state);
                stats.short_reps += 1;
            },
            .rep => {
                self.encodeRepSymbol(enc, dec.dist_or_rep, dec.len, pos_state);
                stats.reps += 1;
                if (dec.len > 1) {
                    mf.skip(buf, cur_off + 1, chunk_end, dec.len - 1);
                }
            },
            .match => {
                self.encodeMatchSymbol(enc, dec.dist_or_rep, dec.len, pos_state);
                stats.matches += 1;
                if (dec.len > 1) {
                    mf.skip(buf, cur_off + 1, chunk_end, dec.len - 1);
                }
            },
        }
    }

    fn encodeRepSymbol(self: *LzmaState, enc: *rc.RangeEncoder, rep_idx: u32, len: u32, pos_state: usize) void {
        enc.encodeBit(&self.is_match[self.state][pos_state], 1);
        enc.encodeBit(&self.is_rep[self.state], 1);
        if (rep_idx == 0) {
            enc.encodeBit(&self.is_rep_g0[self.state], 0);
            enc.encodeBit(&self.is_rep0_long[self.state][pos_state], 1);
        } else {
            enc.encodeBit(&self.is_rep_g0[self.state], 1);
            const dist = self.reps[rep_idx];
            if (rep_idx == 1) {
                enc.encodeBit(&self.is_rep_g1[self.state], 0);
            } else {
                enc.encodeBit(&self.is_rep_g1[self.state], 1);
                if (rep_idx == 2) {
                    enc.encodeBit(&self.is_rep_g2[self.state], 0);
                } else {
                    enc.encodeBit(&self.is_rep_g2[self.state], 1);
                    self.reps[3] = self.reps[2];
                }
                self.reps[2] = self.reps[1];
            }
            self.reps[1] = self.reps[0];
            self.reps[0] = dist;
        }
        self.rep_len.encode(enc, len - kMatchMinLen, pos_state);
        self.state = stateUpdateRep(self.state);
    }

    fn encodeMatchSymbol(self: *LzmaState, enc: *rc.RangeEncoder, dist: u32, len: u32, pos_state: usize) void {
        enc.encodeBit(&self.is_match[self.state][pos_state], 1);
        enc.encodeBit(&self.is_rep[self.state], 0);
        self.match_len.encode(enc, len - kMatchMinLen, pos_state);
        self.encodeDistance(enc, dist, len);
        self.reps[3] = self.reps[2];
        self.reps[2] = self.reps[1];
        self.reps[1] = self.reps[0];
        self.reps[0] = dist;
        self.state = stateUpdateMatch(self.state);
    }

    /// Decode one LZMA chunk of exact `uncompressed_len` bytes into `out_buf[chunk_start .. chunk_start + uncompressed_len]`.
    pub fn decodeChunk(
        self: *LzmaState,
        in_compressed: []const u8,
        out_buf: []u8,
        dict_start: usize,
        chunk_start: usize,
        uncompressed_len: usize,
    ) bool {
        var dec = rc.RangeDecoder.init(in_compressed);
        if (dec.corrupt) return false;

        const pos_mask: usize = (@as(usize, 1) << self.props.pb) - 1;
        const chunk_end = chunk_start + uncompressed_len;
        if (chunk_end > out_buf.len) return false;

        var cur_off: usize = chunk_start;
        while (cur_off < chunk_end) {
            const pos_state: usize = cur_off & pos_mask;
            const hist_avail: usize = cur_off - dict_start;

            if (dec.decodeBit(&self.is_match[self.state][pos_state]) == 0) {
                const prev_byte: u8 = if (hist_avail > 0) out_buf[cur_off - 1] else 0;
                const rep0_off: usize = @as(usize, self.reps[0]) + 1;
                const match_byte: u8 = if (hist_avail >= rep0_off) out_buf[cur_off - rep0_off] else 0;
                out_buf[cur_off] = self.decodeLiteral(&dec, cur_off, prev_byte, match_byte);
                self.state = stateUpdateLiteral(self.state);
                cur_off += 1;
            } else {
                var len: u32 = 0;
                if (dec.decodeBit(&self.is_rep[self.state]) == 1) {
                    if (dec.decodeBit(&self.is_rep_g0[self.state]) == 0) {
                        if (dec.decodeBit(&self.is_rep0_long[self.state][pos_state]) == 0) {
                            // Short rep: 1 byte from rep0
                            const d: usize = @as(usize, self.reps[0]) + 1;
                            if (d > hist_avail) return false;
                            out_buf[cur_off] = out_buf[cur_off - d];
                            self.state = stateUpdateShortRep(self.state);
                            cur_off += 1;
                            continue;
                        }
                    } else {
                        var dist: u32 = 0;
                        if (dec.decodeBit(&self.is_rep_g1[self.state]) == 0) {
                            dist = self.reps[1];
                        } else {
                            if (dec.decodeBit(&self.is_rep_g2[self.state]) == 0) {
                                dist = self.reps[2];
                            } else {
                                dist = self.reps[3];
                                self.reps[3] = self.reps[2];
                            }
                            self.reps[2] = self.reps[1];
                        }
                        self.reps[1] = self.reps[0];
                        self.reps[0] = dist;
                    }
                    len = self.rep_len.decode(&dec, pos_state) + kMatchMinLen;
                    self.state = stateUpdateRep(self.state);
                } else {
                    len = self.match_len.decode(&dec, pos_state) + kMatchMinLen;
                    const dist = self.decodeDistance(&dec, len);
                    self.reps[3] = self.reps[2];
                    self.reps[2] = self.reps[1];
                    self.reps[1] = self.reps[0];
                    self.reps[0] = dist;
                    self.state = stateUpdateMatch(self.state);
                }

                const d: usize = @as(usize, self.reps[0]) + 1;
                if (d > hist_avail or cur_off + len > chunk_end) return false;

                // Bulk-memory copy when non-overlapping, byte copy when overlapping
                if (d >= len) {
                    @branchHint(.likely);
                    @memcpy(out_buf[cur_off .. cur_off + len], out_buf[cur_off - d .. cur_off - d + len]);
                    cur_off += len;
                } else {
                    var k: u32 = 0;
                    while (k < len) : (k += 1) {
                        out_buf[cur_off] = out_buf[cur_off - d];
                        cur_off += 1;
                    }
                }
            }
        }

        return dec.isFinished();
    }
};
