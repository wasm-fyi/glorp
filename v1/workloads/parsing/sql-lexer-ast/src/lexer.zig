pub const TokenKind = enum(u8) {
    eof,
    invalid,
    ident,
    number,
    string,

    // Punctuation & operators
    comma,
    dot,
    semicolon,
    lparen,
    rparen,
    plus,
    minus,
    star,
    slash,
    percent,
    concat, // ||
    eq,
    neq, // != or <>
    lt,
    lte,
    gt,
    gte,

    // Keywords
    kw_select,
    kw_distinct,
    kw_from,
    kw_as,
    kw_where,
    kw_join,
    kw_inner,
    kw_left,
    kw_right,
    kw_full,
    kw_outer,
    kw_cross,
    kw_on,
    kw_group,
    kw_by,
    kw_having,
    kw_order,
    kw_asc,
    kw_desc,
    kw_limit,
    kw_offset,
    kw_with,
    kw_recursive,
    kw_union,
    kw_all,
    kw_and,
    kw_or,
    kw_not,
    kw_in,
    kw_is,
    kw_null,
    kw_between,
    kw_like,
    kw_case,
    kw_when,
    kw_then,
    kw_else,
    kw_end,
    kw_cast,
    kw_exists,
    kw_true,
    kw_false,
};

pub const Token = struct {
    kind: TokenKind,
    start: u32,
    len: u32,
    num_val: i64,
    hash: u64,
};

pub const Lexer = struct {
    src: []const u8,
    pos: usize,

    pub fn init(src: []const u8) Lexer {
        return .{ .src = src, .pos = 0 };
    }

    fn isAlpha(c: u8) bool {
        return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
    }

    fn isDigit(c: u8) bool {
        return c >= '0' and c <= '9';
    }

    fn isAlnum(c: u8) bool {
        return isAlpha(c) or isDigit(c);
    }

    fn toUpper(c: u8) u8 {
        if (c >= 'a' and c <= 'z') return c - 32;
        return c;
    }

    fn eqlIgnoreCase(slice: []const u8, upper_lit: []const u8) bool {
        if (slice.len != upper_lit.len) return false;
        for (slice, upper_lit) |a, b| {
            if (toUpper(a) != b) return false;
        }
        return true;
    }

    fn hashIdentLower(slice: []const u8) u64 {
        var h: u64 = 0xcbf29ce484222325;
        for (slice) |c| {
            const lc: u8 = if (c >= 'A' and c <= 'Z') c + 32 else c;
            h ^= @as(u64, lc);
            h *%= 0x100000001b3;
        }
        return h;
    }

    fn classifyKeyword(slice: []const u8) TokenKind {
        return switch (slice.len) {
            2 => blk: {
                if (eqlIgnoreCase(slice, "AS")) break :blk .kw_as;
                if (eqlIgnoreCase(slice, "ON")) break :blk .kw_on;
                if (eqlIgnoreCase(slice, "BY")) break :blk .kw_by;
                if (eqlIgnoreCase(slice, "OR")) break :blk .kw_or;
                if (eqlIgnoreCase(slice, "IN")) break :blk .kw_in;
                if (eqlIgnoreCase(slice, "IS")) break :blk .kw_is;
                break :blk .ident;
            },
            3 => blk: {
                if (eqlIgnoreCase(slice, "AND")) break :blk .kw_and;
                if (eqlIgnoreCase(slice, "NOT")) break :blk .kw_not;
                if (eqlIgnoreCase(slice, "ASC")) break :blk .kw_asc;
                if (eqlIgnoreCase(slice, "ALL")) break :blk .kw_all;
                if (eqlIgnoreCase(slice, "END")) break :blk .kw_end;
                break :blk .ident;
            },
            4 => blk: {
                if (eqlIgnoreCase(slice, "FROM")) break :blk .kw_from;
                if (eqlIgnoreCase(slice, "JOIN")) break :blk .kw_join;
                if (eqlIgnoreCase(slice, "LEFT")) break :blk .kw_left;
                if (eqlIgnoreCase(slice, "FULL")) break :blk .kw_full;
                if (eqlIgnoreCase(slice, "DESC")) break :blk .kw_desc;
                if (eqlIgnoreCase(slice, "WITH")) break :blk .kw_with;
                if (eqlIgnoreCase(slice, "NULL")) break :blk .kw_null;
                if (eqlIgnoreCase(slice, "LIKE")) break :blk .kw_like;
                if (eqlIgnoreCase(slice, "CASE")) break :blk .kw_case;
                if (eqlIgnoreCase(slice, "WHEN")) break :blk .kw_when;
                if (eqlIgnoreCase(slice, "THEN")) break :blk .kw_then;
                if (eqlIgnoreCase(slice, "ELSE")) break :blk .kw_else;
                if (eqlIgnoreCase(slice, "CAST")) break :blk .kw_cast;
                if (eqlIgnoreCase(slice, "TRUE")) break :blk .kw_true;
                break :blk .ident;
            },
            5 => blk: {
                if (eqlIgnoreCase(slice, "WHERE")) break :blk .kw_where;
                if (eqlIgnoreCase(slice, "INNER")) break :blk .kw_inner;
                if (eqlIgnoreCase(slice, "RIGHT")) break :blk .kw_right;
                if (eqlIgnoreCase(slice, "OUTER")) break :blk .kw_outer;
                if (eqlIgnoreCase(slice, "CROSS")) break :blk .kw_cross;
                if (eqlIgnoreCase(slice, "GROUP")) break :blk .kw_group;
                if (eqlIgnoreCase(slice, "ORDER")) break :blk .kw_order;
                if (eqlIgnoreCase(slice, "LIMIT")) break :blk .kw_limit;
                if (eqlIgnoreCase(slice, "UNION")) break :blk .kw_union;
                if (eqlIgnoreCase(slice, "FALSE")) break :blk .kw_false;
                break :blk .ident;
            },
            6 => blk: {
                if (eqlIgnoreCase(slice, "SELECT")) break :blk .kw_select;
                if (eqlIgnoreCase(slice, "HAVING")) break :blk .kw_having;
                if (eqlIgnoreCase(slice, "OFFSET")) break :blk .kw_offset;
                if (eqlIgnoreCase(slice, "EXISTS")) break :blk .kw_exists;
                break :blk .ident;
            },
            7 => blk: {
                if (eqlIgnoreCase(slice, "BETWEEN")) break :blk .kw_between;
                break :blk .ident;
            },
            8 => blk: {
                if (eqlIgnoreCase(slice, "DISTINCT")) break :blk .kw_distinct;
                break :blk .ident;
            },
            9 => blk: {
                if (eqlIgnoreCase(slice, "RECURSIVE")) break :blk .kw_recursive;
                break :blk .ident;
            },
            else => .ident,
        };
    }

    fn skipWhitespaceAndComments(self: *Lexer) void {
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (c == ' ' or c == '\t' or c == '\n' or c == '\r') {
                self.pos += 1;
            } else if (c == '-' and self.pos + 1 < self.src.len and self.src[self.pos + 1] == '-') {
                self.pos += 2;
                while (self.pos < self.src.len and self.src[self.pos] != '\n') {
                    self.pos += 1;
                }
            } else if (c == '/' and self.pos + 1 < self.src.len and self.src[self.pos + 1] == '*') {
                self.pos += 2;
                while (self.pos + 1 < self.src.len) {
                    if (self.src[self.pos] == '*' and self.src[self.pos + 1] == '/') {
                        self.pos += 2;
                        break;
                    }
                    self.pos += 1;
                }
            } else {
                break;
            }
        }
    }

    pub fn nextToken(self: *Lexer) Token {
        self.skipWhitespaceAndComments();
        if (self.pos >= self.src.len) {
            return .{ .kind = .eof, .start = @intCast(self.pos), .len = 0, .num_val = 0, .hash = 0 };
        }

        const start = self.pos;
        const c = self.src[self.pos];

        // Identifiers and keywords
        if (isAlpha(c)) {
            self.pos += 1;
            while (self.pos < self.src.len and isAlnum(self.src[self.pos])) {
                self.pos += 1;
            }
            const slice = self.src[start..self.pos];
            const kind = classifyKeyword(slice);
            return .{
                .kind = kind,
                .start = @intCast(start),
                .len = @intCast(slice.len),
                .num_val = 0,
                .hash = hashIdentLower(slice),
            };
        }

        // Double-quoted identifier
        if (c == '"') {
            self.pos += 1;
            const inner_start = self.pos;
            while (self.pos < self.src.len and self.src[self.pos] != '"') {
                self.pos += 1;
            }
            const slice = self.src[inner_start..self.pos];
            if (self.pos < self.src.len) self.pos += 1;
            return .{
                .kind = .ident,
                .start = @intCast(inner_start),
                .len = @intCast(slice.len),
                .num_val = 0,
                .hash = hashIdentLower(slice),
            };
        }

        // Single-quoted string literal with '' escaping
        if (c == '\'') {
            self.pos += 1;
            var h: u64 = 0xcbf29ce484222325;
            while (self.pos < self.src.len) {
                const sc = self.src[self.pos];
                self.pos += 1;
                if (sc == '\'') {
                    if (self.pos < self.src.len and self.src[self.pos] == '\'') {
                        self.pos += 1;
                        h ^= @as(u64, '\'');
                        h *%= 0x100000001b3;
                    } else {
                        break;
                    }
                } else {
                    h ^= @as(u64, sc);
                    h *%= 0x100000001b3;
                }
            }
            return .{
                .kind = .string,
                .start = @intCast(start),
                .len = @intCast(self.pos - start),
                .num_val = @intCast(self.pos - start),
                .hash = h,
            };
        }

        // Numeric literal (integer or scaled decimal * 100)
        if (isDigit(c)) {
            var val: i64 = 0;
            while (self.pos < self.src.len and isDigit(self.src[self.pos])) {
                val = val *% 10 +% @as(i64, self.src[self.pos] - '0');
                self.pos += 1;
            }
            if (self.pos + 1 < self.src.len and self.src[self.pos] == '.' and isDigit(self.src[self.pos + 1])) {
                self.pos += 1;
                var frac_digits: u32 = 0;
                while (self.pos < self.src.len and isDigit(self.src[self.pos])) {
                    if (frac_digits < 3) {
                        val = val *% 10 +% @as(i64, self.src[self.pos] - '0');
                        frac_digits += 1;
                    }
                    self.pos += 1;
                }
            }
            return .{
                .kind = .number,
                .start = @intCast(start),
                .len = @intCast(self.pos - start),
                .num_val = val,
                .hash = @bitCast(val),
            };
        }

        // Operators and punctuation
        self.pos += 1;
        const kind: TokenKind = switch (c) {
            ',' => .comma,
            '.' => .dot,
            ';' => .semicolon,
            '(' => .lparen,
            ')' => .rparen,
            '+' => .plus,
            '-' => .minus,
            '*' => .star,
            '/' => .slash,
            '%' => .percent,
            '=' => .eq,
            '!' => blk: {
                if (self.pos < self.src.len and self.src[self.pos] == '=') {
                    self.pos += 1;
                    break :blk .neq;
                }
                break :blk .invalid;
            },
            '|' => blk: {
                if (self.pos < self.src.len and self.src[self.pos] == '|') {
                    self.pos += 1;
                    break :blk .concat;
                }
                break :blk .invalid;
            },
            '<' => blk: {
                if (self.pos < self.src.len) {
                    if (self.src[self.pos] == '=') {
                        self.pos += 1;
                        break :blk .lte;
                    } else if (self.src[self.pos] == '>') {
                        self.pos += 1;
                        break :blk .neq;
                    }
                }
                break :blk .lt;
            },
            '>' => blk: {
                if (self.pos < self.src.len and self.src[self.pos] == '=') {
                    self.pos += 1;
                    break :blk .gte;
                }
                break :blk .gt;
            },
            else => .invalid,
        };

        return .{
            .kind = kind,
            .start = @intCast(start),
            .len = @intCast(self.pos - start),
            .num_val = 0,
            .hash = @intFromEnum(kind),
        };
    }
};
