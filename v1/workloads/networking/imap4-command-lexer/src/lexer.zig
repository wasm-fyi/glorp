const std = @import("std");
const types = @import("types.zig");

pub const TokenKind = enum(u8) {
    atom = 0,
    quoted,
    literal,
    lparen,
    rparen,
    lbracket,
    rbracket,
    lt,
    gt,
    crlf,
};

pub const Token = struct {
    kind: TokenKind,
    text: []const u8,
    literal_info: types.LiteralInfo = .{},
};

pub const MAX_STREAM_BUF: usize = 16384;
pub const MAX_CMD_TOKENS: usize = 128;

pub const StreamLexer = struct {
    buf: [MAX_STREAM_BUF]u8 = @splat(0),
    len: usize = 0,
    cursor: usize = 0,
    in_literal: bool = false,
    lit_mode: types.LiteralMode = .none,
    lit_remaining: u32 = 0,
    lit_total: u32 = 0,
    lit_hasher: std.hash.Wyhash = undefined,
    awaiting_sync_ack: bool = false,
    sync_continuations_sent: u32 = 0,

    pub fn reset(self: *StreamLexer) void {
        self.len = 0;
        self.cursor = 0;
        self.in_literal = false;
        self.lit_mode = .none;
        self.lit_remaining = 0;
        self.lit_total = 0;
        self.awaiting_sync_ack = false;
        self.sync_continuations_sent = 0;
    }

    pub fn compact(self: *StreamLexer) void {
        if (self.cursor == 0) return;
        const rem = self.len - self.cursor;
        if (rem > 0) {
            std.mem.copyForwards(u8, self.buf[0..rem], self.buf[self.cursor..self.len]);
        }
        self.len = rem;
        self.cursor = 0;
    }

    pub fn feed(self: *StreamLexer, chunk: []const u8) types.ParseError!void {
        if (self.len + chunk.len > MAX_STREAM_BUF) {
            self.compact();
            if (self.len + chunk.len > MAX_STREAM_BUF) return types.ParseError.OutOfCapacity;
        }
        @memcpy(self.buf[self.len .. self.len + chunk.len], chunk);
        self.len += chunk.len;
    }

    /// Checks whether a complete IMAP4rev2 command line (including any literal payloads)
    /// is available in the buffer, returning the end offset of that command frame.
    pub fn probeCompleteCommand(self: *StreamLexer) types.ParseError!?usize {
        var pos = self.cursor;
        while (pos < self.len) {
            const b = self.buf[pos];
            if (b == '"') {
                pos += 1;
                var closed = false;
                while (pos < self.len) {
                    const qb = self.buf[pos];
                    pos += 1;
                    if (qb == '\\') {
                        if (pos >= self.len) return null;
                        pos += 1;
                    } else if (qb == '"') {
                        closed = true;
                        break;
                    }
                }
                if (!closed) return null;
                continue;
            }

            if (b == '{' or (b == '~' and pos + 1 < self.len and self.buf[pos + 1] == '{')) {
                const is_bin = (b == '~');
                var lp = pos + @as(usize, if (is_bin) 2 else 1);
                var lit_len: u32 = 0;
                var digits: usize = 0;
                while (lp < self.len and self.buf[lp] >= '0' and self.buf[lp] <= '9') {
                    lit_len = lit_len *| 10 +| (self.buf[lp] - '0');
                    digits += 1;
                    lp += 1;
                }
                if (lp >= self.len) return null;
                var non_sync = false;
                if (self.buf[lp] == '+') {
                    non_sync = true;
                    lp += 1;
                }
                if (lp + 2 >= self.len) return null;
                if (digits > 0 and self.buf[lp] == '}' and self.buf[lp + 1] == '\r' and self.buf[lp + 2] == '\n') {
                    const lit_start = lp + 3;
                    if (lit_start + lit_len > self.len) return null;
                    pos = lit_start + lit_len;
                    continue;
                }
            }

            if (b == '\r') {
                if (pos + 1 >= self.len) return null;
                if (self.buf[pos + 1] == '\n') {
                    return pos + 2;
                }
                return types.ParseError.ExpectedCrlf;
            }
            pos += 1;
        }
        return null;
    }

    pub fn isAtomChar(c: u8) bool {
        if (c <= 0x20 or c >= 0x7f) return false;
        return switch (c) {
            '(', ')', '{', '%', '*', '"', '\\', ']', '[', '<', '>' => false,
            else => true,
        };
    }

    pub fn isTagChar(c: u8) bool {
        if (c == '+') return false;
        return isAtomChar(c);
    }

    /// Tokenize a single complete command frame [cursor .. frame_end) using `alloc`.
    pub fn tokenizeFrame(
        self: *StreamLexer,
        frame_end: usize,
        alloc: std.mem.Allocator,
        out_tokens: []Token,
    ) types.ParseError!usize {
        var count: usize = 0;
        var pos = self.cursor;

        while (pos < frame_end) {
            const b = self.buf[pos];
            if (b == ' ') {
                pos += 1;
                continue;
            }
            if (count >= out_tokens.len) return types.ParseError.OutOfCapacity;

            if (b == '\r' and pos + 1 < frame_end and self.buf[pos + 1] == '\n') {
                out_tokens[count] = .{ .kind = .crlf, .text = self.buf[pos .. pos + 2] };
                count += 1;
                pos += 2;
                break;
            }

            if (b == '(') {
                out_tokens[count] = .{ .kind = .lparen, .text = self.buf[pos .. pos + 1] };
                count += 1;
                pos += 1;
                continue;
            }
            if (b == ')') {
                out_tokens[count] = .{ .kind = .rparen, .text = self.buf[pos .. pos + 1] };
                count += 1;
                pos += 1;
                continue;
            }
            if (b == '[') {
                out_tokens[count] = .{ .kind = .lbracket, .text = self.buf[pos .. pos + 1] };
                count += 1;
                pos += 1;
                continue;
            }
            if (b == ']') {
                out_tokens[count] = .{ .kind = .rbracket, .text = self.buf[pos .. pos + 1] };
                count += 1;
                pos += 1;
                continue;
            }
            if (b == '<') {
                out_tokens[count] = .{ .kind = .lt, .text = self.buf[pos .. pos + 1] };
                count += 1;
                pos += 1;
                continue;
            }
            if (b == '>') {
                out_tokens[count] = .{ .kind = .gt, .text = self.buf[pos .. pos + 1] };
                count += 1;
                pos += 1;
                continue;
            }

            if (b == '"') {
                pos += 1;
                var tmp = try alloc.alloc(u8, frame_end - pos);
                var w: usize = 0;
                while (pos < frame_end) {
                    const c = self.buf[pos];
                    pos += 1;
                    if (c == '"') break;
                    if (c == '\\') {
                        if (pos >= frame_end) return types.ParseError.UnexpectedEof;
                        tmp[w] = self.buf[pos];
                        w += 1;
                        pos += 1;
                    } else {
                        tmp[w] = c;
                        w += 1;
                    }
                }
                out_tokens[count] = .{ .kind = .quoted, .text = tmp[0..w] };
                count += 1;
                continue;
            }

            if (b == '{' or (b == '~' and pos + 1 < frame_end and self.buf[pos + 1] == '{')) {
                const is_bin = (b == '~');
                pos += if (is_bin) 2 else 1;
                var lit_len: u32 = 0;
                while (pos < frame_end and self.buf[pos] >= '0' and self.buf[pos] <= '9') {
                    lit_len = lit_len * 10 + (self.buf[pos] - '0');
                    pos += 1;
                }
                var non_sync = false;
                if (pos < frame_end and self.buf[pos] == '+') {
                    non_sync = true;
                    pos += 1;
                }
                if (pos + 2 >= frame_end or self.buf[pos] != '}' or self.buf[pos + 1] != '\r' or self.buf[pos + 2] != '\n') {
                    return types.ParseError.InvalidLiteral;
                }
                pos += 3;
                if (pos + lit_len > frame_end) return types.ParseError.InvalidLiteral;

                const payload = self.buf[pos .. pos + lit_len];
                pos += lit_len;

                const mode: types.LiteralMode = if (is_bin) .binary_non_sync else (if (non_sync) .non_sync else .sync);
                if (mode == .sync) {
                    self.sync_continuations_sent += 1;
                }
                const digest = std.hash.Wyhash.hash(0x9e3779b97f4a7c15, payload);
                const copy_slice = try alloc.dupe(u8, payload);
                out_tokens[count] = .{
                    .kind = .literal,
                    .text = copy_slice,
                    .literal_info = .{ .mode = mode, .length = lit_len, .digest = digest },
                };
                count += 1;
                continue;
            }

            // Atom / wildcard / resp-text token
            const start = pos;
            while (pos < frame_end) {
                const c = self.buf[pos];
                if (c == ' ' or c == '(' or c == ')' or c == '[' or c == ']' or
                    c == '<' or c == '>' or c == '"' or c == '{' or c == '\r')
                {
                    break;
                }
                if (c == '~' and pos + 1 < frame_end and self.buf[pos + 1] == '{') break;
                pos += 1;
            }
            const copy_slice = try alloc.dupe(u8, self.buf[start..pos]);
            out_tokens[count] = .{ .kind = .atom, .text = copy_slice };
            count += 1;
        }

        self.cursor = frame_end;
        return count;
    }
};
