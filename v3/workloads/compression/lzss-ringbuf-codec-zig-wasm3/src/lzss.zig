const mf = @import("bst_matchfinder.zig");

pub const EncodeStats = struct {
    compressed_len: usize,
    literals: u32,
    matches: u32,
    match_bytes: u32,
    flag_groups: u32,
};

pub const LzssError = error{
    OutputOverflow,
    InvalidHeader,
    CorruptStream,
    LengthMismatch,
};

pub const LzssCodec = struct {
    finder: mf.BstMatchfinder,
    dec_buf: [mf.N + mf.F - 1]u8,

    pub fn compress(self: *LzssCodec, input: []const u8, output: []u8) LzssError!EncodeStats {
        if (output.len < 4) return LzssError.OutputOverflow;

        const orig_len: u32 = @intCast(input.len);
        output[0] = @truncate(orig_len);
        output[1] = @truncate(orig_len >> 8);
        output[2] = @truncate(orig_len >> 16);
        output[3] = @truncate(orig_len >> 24);
        var out_pos: usize = 4;

        if (input.len == 0) {
            return .{
                .compressed_len = out_pos,
                .literals = 0,
                .matches = 0,
                .match_bytes = 0,
                .flag_groups = 0,
            };
        }

        self.finder.reset();

        var code_buf: [17]u8 = undefined;
        code_buf[0] = 0;
        var code_buf_ptr: usize = 1;
        var mask: u8 = 1;
        var s: usize = 0;
        var r: usize = mf.N - mf.F;
        var in_pos: usize = 0;

        var literals: u32 = 0;
        var matches: u32 = 0;
        var match_bytes: u32 = 0;
        var flag_groups: u32 = 0;

        var len: usize = 0;
        while (len < mf.F and in_pos < input.len) : (len += 1) {
            self.finder.text_buf[r + len] = input[in_pos];
            in_pos += 1;
        }
        if (len == 0) {
            return .{
                .compressed_len = out_pos,
                .literals = 0,
                .matches = 0,
                .match_bytes = 0,
                .flag_groups = 0,
            };
        }

        for (1..(mf.F + 1)) |i| {
            self.finder.insertNode(r - i);
        }
        self.finder.insertNode(r);

        while (len > 0) {
            if (self.finder.match_length > len) {
                self.finder.match_length = len;
            }
            if (self.finder.match_length <= mf.THRESHOLD) {
                self.finder.match_length = 1;
                code_buf[0] |= mask;
                code_buf[code_buf_ptr] = self.finder.text_buf[r];
                code_buf_ptr += 1;
                literals += 1;
            } else {
                const pos_lo: u8 = @truncate(self.finder.match_position);
                const pos_hi_len: u8 = @truncate(((self.finder.match_position >> 4) & 0xF0) |
                    (self.finder.match_length - (mf.THRESHOLD + 1)));
                code_buf[code_buf_ptr] = pos_lo;
                code_buf[code_buf_ptr + 1] = pos_hi_len;
                code_buf_ptr += 2;
                matches += 1;
                match_bytes += @intCast(self.finder.match_length);
            }

            mask <<= 1;
            if (mask == 0) {
                if (out_pos + code_buf_ptr > output.len) return LzssError.OutputOverflow;
                for (0..code_buf_ptr) |i| {
                    output[out_pos + i] = code_buf[i];
                }
                out_pos += code_buf_ptr;
                code_buf[0] = 0;
                code_buf_ptr = 1;
                mask = 1;
                flag_groups += 1;
            }

            const last_match_length = self.finder.match_length;
            var i: usize = 0;
            while (i < last_match_length and in_pos < input.len) : (i += 1) {
                self.finder.deleteNode(s);
                const c = input[in_pos];
                in_pos += 1;
                self.finder.text_buf[s] = c;
                if (s < mf.F - 1) {
                    self.finder.text_buf[s + mf.N] = c;
                }
                s = (s + 1) & (mf.N - 1);
                r = (r + 1) & (mf.N - 1);
                self.finder.insertNode(r);
            }
            while (i < last_match_length) : (i += 1) {
                self.finder.deleteNode(s);
                s = (s + 1) & (mf.N - 1);
                r = (r + 1) & (mf.N - 1);
                len -= 1;
                if (len != 0) {
                    self.finder.insertNode(r);
                }
            }
        }

        if (code_buf_ptr > 1) {
            if (out_pos + code_buf_ptr > output.len) return LzssError.OutputOverflow;
            for (0..code_buf_ptr) |i| {
                output[out_pos + i] = code_buf[i];
            }
            out_pos += code_buf_ptr;
            flag_groups += 1;
        }

        return .{
            .compressed_len = out_pos,
            .literals = literals,
            .matches = matches,
            .match_bytes = match_bytes,
            .flag_groups = flag_groups,
        };
    }

    pub fn decompress(self: *LzssCodec, input: []const u8, output: []u8) LzssError!usize {
        if (input.len < 4) return LzssError.InvalidHeader;

        const orig_len: usize = @as(usize, input[0]) |
            (@as(usize, input[1]) << 8) |
            (@as(usize, input[2]) << 16) |
            (@as(usize, input[3]) << 24);
        if (orig_len > output.len) return LzssError.OutputOverflow;
        if (orig_len == 0) return 0;

        for (0..(mf.N - mf.F)) |i| {
            self.dec_buf[i] = ' ';
        }
        var r: usize = mf.N - mf.F;
        var flags: u32 = 0;
        var in_pos: usize = 4;
        var out_pos: usize = 0;

        while (out_pos < orig_len) {
            flags >>= 1;
            if ((flags & 256) == 0) {
                if (in_pos >= input.len) return LzssError.CorruptStream;
                flags = @as(u32, input[in_pos]) | 0xFF00;
                in_pos += 1;
            }

            if ((flags & 1) != 0) {
                if (in_pos >= input.len) return LzssError.CorruptStream;
                const c = input[in_pos];
                in_pos += 1;
                output[out_pos] = c;
                out_pos += 1;
                self.dec_buf[r] = c;
                r = (r + 1) & (mf.N - 1);
            } else {
                if (in_pos + 1 >= input.len) return LzssError.CorruptStream;
                const lo: usize = input[in_pos];
                const hi: usize = input[in_pos + 1];
                in_pos += 2;
                const offset: usize = lo | ((hi & 0xF0) << 4);
                const mlen: usize = (hi & 0x0F) + mf.THRESHOLD + 1;
                if (out_pos + mlen > orig_len) return LzssError.LengthMismatch;

                for (0..mlen) |k| {
                    const c = self.dec_buf[(offset + k) & (mf.N - 1)];
                    output[out_pos] = c;
                    out_pos += 1;
                    self.dec_buf[r] = c;
                    r = (r + 1) & (mf.N - 1);
                }
            }
        }

        if (in_pos != input.len) return LzssError.CorruptStream;
        return out_pos;
    }
};
