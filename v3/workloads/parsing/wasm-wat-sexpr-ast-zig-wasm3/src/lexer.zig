const std = @import("std");

pub const TokKind = enum(u8) {
    lparen,
    rparen,
    keyword,
    id,
    string,
    int_lit,
    float_lit,
    eof,
    err,
};

pub const Token = struct {
    kind: TokKind,
    start: u32,
    len: u32,
};

pub const Lexer = struct {
    src: []const u8,
    pos: u32,

    pub fn init(src: []const u8) Lexer {
        return .{ .src = src, .pos = 0 };
    }

    fn skipWhitespaceAndComments(self: *Lexer) bool {
        const n: u32 = @intCast(self.src.len);
        const space_vec: @Vector(16, u8) = @splat(' ');
        const tab_vec: @Vector(16, u8) = @splat('\t');
        const nl_vec: @Vector(16, u8) = @splat('\n');
        const cr_vec: @Vector(16, u8) = @splat('\r');

        while (self.pos < n) {
            // SIMD128 16-byte whitespace fast-skip
            while (self.pos + 16 <= n) {
                const chunk: @Vector(16, u8) = self.src[self.pos..][0..16].*;
                const is_ws = (chunk == space_vec) | (chunk == tab_vec) | (chunk == nl_vec) | (chunk == cr_vec);
                const mask: u16 = @bitCast(is_ws);
                if (mask == 0xFFFF) {
                    self.pos += 16;
                } else {
                    const skip: u32 = @ctz(~mask);
                    self.pos += skip;
                    break;
                }
            }
            while (self.pos < n and isSpace(self.src[self.pos])) {
                self.pos += 1;
            }
            if (self.pos + 1 < n and self.src[self.pos] == ';' and self.src[self.pos + 1] == ';') {
                self.pos += 2;
                while (self.pos < n and self.src[self.pos] != '\n') {
                    self.pos += 1;
                }
                continue;
            }
            if (self.pos + 1 < n and self.src[self.pos] == '(' and self.src[self.pos + 1] == ';') {
                self.pos += 2;
                var depth: u32 = 1;
                while (self.pos < n and depth > 0) {
                    if (self.pos + 1 < n and self.src[self.pos] == '(' and self.src[self.pos + 1] == ';') {
                        depth += 1;
                        self.pos += 2;
                    } else if (self.pos + 1 < n and self.src[self.pos] == ';' and self.src[self.pos + 1] == ')') {
                        depth -= 1;
                        self.pos += 2;
                    } else {
                        self.pos += 1;
                    }
                }
                if (depth != 0) return false;
                continue;
            }
            break;
        }
        return true;
    }

    fn isSpace(c: u8) bool {
        return c == ' ' or c == '\t' or c == '\n' or c == '\r';
    }

    fn isDelim(c: u8) bool {
        return isSpace(c) or c == '(' or c == ')' or c == '"' or c == ';';
    }

    pub fn next(self: *Lexer) Token {
        if (!self.skipWhitespaceAndComments()) {
            return .{ .kind = .err, .start = self.pos, .len = 0 };
        }
        const n: u32 = @intCast(self.src.len);
        if (self.pos >= n) {
            return .{ .kind = .eof, .start = self.pos, .len = 0 };
        }
        const start = self.pos;
        const c = self.src[start];
        if (c == '(') {
            self.pos += 1;
            return .{ .kind = .lparen, .start = start, .len = 1 };
        }
        if (c == ')') {
            self.pos += 1;
            return .{ .kind = .rparen, .start = start, .len = 1 };
        }
        if (c == '"') {
            self.pos += 1;
            while (self.pos < n) {
                const ch = self.src[self.pos];
                if (ch == '\\') {
                    self.pos += 2;
                    continue;
                }
                if (ch == '"') {
                    self.pos += 1;
                    return .{ .kind = .string, .start = start + 1, .len = self.pos - start - 2 };
                }
                self.pos += 1;
            }
            return .{ .kind = .err, .start = start, .len = self.pos - start };
        }
        while (self.pos < n and !isDelim(self.src[self.pos])) {
            self.pos += 1;
        }
        const slice = self.src[start..self.pos];
        const len: u32 = @intCast(slice.len);
        if (c == '$') {
            return .{ .kind = .id, .start = start, .len = len };
        }
        if (looksLikeNumber(slice)) {
            if (isFloatLiteral(slice)) {
                return .{ .kind = .float_lit, .start = start, .len = len };
            }
            return .{ .kind = .int_lit, .start = start, .len = len };
        }
        return .{ .kind = .keyword, .start = start, .len = len };
    }

    pub fn lexeme(self: *const Lexer, tok: Token) []const u8 {
        return self.src[tok.start .. tok.start + tok.len];
    }
};

fn looksLikeNumber(s: []const u8) bool {
    if (s.len == 0) return false;
    var i: usize = 0;
    if (s[0] == '+' or s[0] == '-') {
        if (s.len == 1) return false;
        i = 1;
    }
    const c = s[i];
    if (c >= '0' and c <= '9') return true;
    if (std.mem.eql(u8, s[i..], "inf") or std.mem.startsWith(u8, s[i..], "nan")) return true;
    return false;
}

fn isFloatLiteral(s: []const u8) bool {
    if (std.mem.indexOfScalar(u8, s, '.') != null) return true;
    if (std.mem.startsWith(u8, s, "inf") or std.mem.startsWith(u8, s, "-inf") or std.mem.startsWith(u8, s, "+inf")) return true;
    if (std.mem.indexOf(u8, s, "nan") != null) return true;
    if (!std.mem.startsWith(u8, s, "0x") and !std.mem.startsWith(u8, s, "-0x") and !std.mem.startsWith(u8, s, "+0x")) {
        if (std.mem.indexOfAny(u8, s, "eE") != null) return true;
    } else {
        if (std.mem.indexOfAny(u8, s, "pP") != null) return true;
    }
    return false;
}
