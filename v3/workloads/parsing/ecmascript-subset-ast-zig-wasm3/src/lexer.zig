const std = @import("std");

pub const TokKind = enum(u8) {
    eof = 0,
    ident,
    private_ident, // #field
    number,
    string,
    template_no_sub, // `abc`
    template_head, // `abc${
    template_middle, // }def${
    template_tail, // }ghi`

    // Keywords
    kw_var,
    kw_let,
    kw_const,
    kw_function,
    kw_return,
    kw_if,
    kw_else,
    kw_for,
    kw_while,
    kw_do,
    kw_switch,
    kw_case,
    kw_default,
    kw_break,
    kw_continue,
    kw_try,
    kw_catch,
    kw_finally,
    kw_throw,
    kw_new,
    kw_delete,
    kw_typeof,
    kw_void,
    kw_in,
    kw_instanceof,
    kw_this,
    kw_super,
    kw_class,
    kw_extends,
    kw_static,
    kw_async,
    kw_await,
    kw_true,
    kw_false,
    kw_null,
    kw_of,
    kw_get,
    kw_set,
    kw_export,
    kw_import,

    // Punctuators
    lparen,
    rparen,
    lbracket,
    rbracket,
    lbrace,
    rbrace,
    dot,
    ellipsis, // ...
    semi,
    comma,
    colon,
    question,
    question_dot, // ?.
    arrow, // =>
    plus,
    minus,
    star,
    star_star, // **
    slash,
    percent,
    plus_plus,
    minus_minus,
    tilde,
    bang,
    amp,
    pipe,
    caret,
    shl,
    shr,
    ushr, // >>>
    lt,
    le,
    gt,
    ge,
    eq_eq,
    eq_eq_eq,
    not_eq,
    not_eq_eq,
    and_and,
    or_or,
    nullish, // ??
    eq,
    plus_eq,
    minus_eq,
    star_eq,
    star_star_eq,
    slash_eq,
    percent_eq,
    shl_eq,
    shr_eq,
    ushr_eq,
    amp_eq,
    pipe_eq,
    caret_eq,
    and_and_eq,
    or_or_eq,
    nullish_eq,
};

pub const Token = struct {
    kind: TokKind = .eof,
    had_newline_before: bool = false,
    start: u32 = 0,
    len: u16 = 0,
    line: u16 = 1,
    hash: u32 = 0,
};

pub fn hashSlice32(s: []const u8) u32 {
    var h: u32 = 2166136261;
    for (s) |b| {
        h ^= b;
        h *%= 16777619;
    }
    return h;
}

fn classifyKeyword(s: []const u8) TokKind {
    if (s.len < 2 or s.len > 10) return .ident;
    if (std.mem.eql(u8, s, "var")) return .kw_var;
    if (std.mem.eql(u8, s, "let")) return .kw_let;
    if (std.mem.eql(u8, s, "const")) return .kw_const;
    if (std.mem.eql(u8, s, "function")) return .kw_function;
    if (std.mem.eql(u8, s, "return")) return .kw_return;
    if (std.mem.eql(u8, s, "if")) return .kw_if;
    if (std.mem.eql(u8, s, "else")) return .kw_else;
    if (std.mem.eql(u8, s, "for")) return .kw_for;
    if (std.mem.eql(u8, s, "while")) return .kw_while;
    if (std.mem.eql(u8, s, "do")) return .kw_do;
    if (std.mem.eql(u8, s, "switch")) return .kw_switch;
    if (std.mem.eql(u8, s, "case")) return .kw_case;
    if (std.mem.eql(u8, s, "default")) return .kw_default;
    if (std.mem.eql(u8, s, "break")) return .kw_break;
    if (std.mem.eql(u8, s, "continue")) return .kw_continue;
    if (std.mem.eql(u8, s, "try")) return .kw_try;
    if (std.mem.eql(u8, s, "catch")) return .kw_catch;
    if (std.mem.eql(u8, s, "finally")) return .kw_finally;
    if (std.mem.eql(u8, s, "throw")) return .kw_throw;
    if (std.mem.eql(u8, s, "new")) return .kw_new;
    if (std.mem.eql(u8, s, "delete")) return .kw_delete;
    if (std.mem.eql(u8, s, "typeof")) return .kw_typeof;
    if (std.mem.eql(u8, s, "void")) return .kw_void;
    if (std.mem.eql(u8, s, "in")) return .kw_in;
    if (std.mem.eql(u8, s, "instanceof")) return .kw_instanceof;
    if (std.mem.eql(u8, s, "this")) return .kw_this;
    if (std.mem.eql(u8, s, "super")) return .kw_super;
    if (std.mem.eql(u8, s, "class")) return .kw_class;
    if (std.mem.eql(u8, s, "extends")) return .kw_extends;
    if (std.mem.eql(u8, s, "static")) return .kw_static;
    if (std.mem.eql(u8, s, "async")) return .kw_async;
    if (std.mem.eql(u8, s, "await")) return .kw_await;
    if (std.mem.eql(u8, s, "true")) return .kw_true;
    if (std.mem.eql(u8, s, "false")) return .kw_false;
    if (std.mem.eql(u8, s, "null")) return .kw_null;
    if (std.mem.eql(u8, s, "of")) return .kw_of;
    if (std.mem.eql(u8, s, "get")) return .kw_get;
    if (std.mem.eql(u8, s, "set")) return .kw_set;
    if (std.mem.eql(u8, s, "export")) return .kw_export;
    if (std.mem.eql(u8, s, "import")) return .kw_import;
    return .ident;
}

inline fn isIdentStart(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_' or c == '$';
}

inline fn isIdentCont(c: u8) bool {
    return isIdentStart(c) or (c >= '0' and c <= '9');
}

pub const MAX_TOKENS: usize = 4096;

/// Tokenizes an entire ECMAScript source buffer into a flat token slice,
/// accurately tracking LineTerminators (including inside /* ... \n ... */) and template literal nesting.
pub fn tokenize(src: []const u8, out: []Token) usize {
    var pos: usize = 0;
    var line: u16 = 1;
    var count: usize = 0;
    // Track brace depths inside `${ ... }` template expressions
    var tpl_brace_stack: [16]u16 = @splat(0);
    var tpl_depth: usize = 0;
    var brace_depth: u16 = 0;

    while (count + 1 < out.len) {
        var had_nl = false;

        // Skip whitespace and comments, tracking any LineTerminator!
        while (pos < src.len) {
            const c = src[pos];
            if (c == ' ' or c == '\t' or c == 0x0B or c == 0x0C) {
                pos += 1;
            } else if (c == '\n') {
                pos += 1;
                line +%= 1;
                had_nl = true;
            } else if (c == '\r') {
                pos += 1;
                if (pos < src.len and src[pos] == '\n') pos += 1;
                line +%= 1;
                had_nl = true;
            } else if (c == '/' and pos + 1 < src.len and src[pos + 1] == '/') {
                pos += 2;
                while (pos < src.len and src[pos] != '\n' and src[pos] != '\r') : (pos += 1) {}
            } else if (c == '/' and pos + 1 < src.len and src[pos + 1] == '*') {
                pos += 2;
                while (pos + 1 < src.len) {
                    if (src[pos] == '*' and src[pos + 1] == '/') {
                        pos += 2;
                        break;
                    }
                    if (src[pos] == '\n') {
                        line +%= 1;
                        had_nl = true;
                    } else if (src[pos] == '\r') {
                        line +%= 1;
                        had_nl = true;
                    }
                    pos += 1;
                }
            } else {
                break;
            }
        }

        if (pos >= src.len) break;

        const start = pos;
        const tok_line = line;
        const c = src[pos];

        // Check if '}' closes an active template literal `${ ... }`
        if (c == '}' and tpl_depth > 0 and brace_depth == tpl_brace_stack[tpl_depth - 1]) {
            pos += 1;
            const body_start = pos;
            var is_tail = true;
            while (pos < src.len) {
                if (src[pos] == '\\' and pos + 1 < src.len) {
                    pos += 2;
                    continue;
                }
                if (src[pos] == '`') {
                    pos += 1;
                    tpl_depth -= 1;
                    break;
                }
                if (src[pos] == '$' and pos + 1 < src.len and src[pos + 1] == '{') {
                    pos += 2;
                    is_tail = false;
                    break;
                }
                if (src[pos] == '\n') line +%= 1;
                pos += 1;
            }
            const slice = src[body_start..pos];
            out[count] = .{
                .kind = if (is_tail) .template_tail else .template_middle,
                .had_newline_before = had_nl,
                .start = @intCast(body_start),
                .len = @intCast(@min(slice.len, 65535)),
                .line = tok_line,
                .hash = hashSlice32(slice),
            };
            count += 1;
            continue;
        }

        // Template literal start: `...`
        if (c == '`') {
            pos += 1;
            const body_start = pos;
            var has_sub = false;
            while (pos < src.len) {
                if (src[pos] == '\\' and pos + 1 < src.len) {
                    pos += 2;
                    continue;
                }
                if (src[pos] == '`') {
                    pos += 1;
                    break;
                }
                if (src[pos] == '$' and pos + 1 < src.len and src[pos + 1] == '{') {
                    pos += 2;
                    has_sub = true;
                    if (tpl_depth < tpl_brace_stack.len) {
                        tpl_brace_stack[tpl_depth] = brace_depth;
                        tpl_depth += 1;
                    }
                    break;
                }
                if (src[pos] == '\n') line +%= 1;
                pos += 1;
            }
            const slice = src[body_start..pos];
            out[count] = .{
                .kind = if (has_sub) .template_head else .template_no_sub,
                .had_newline_before = had_nl,
                .start = @intCast(body_start),
                .len = @intCast(@min(slice.len, 65535)),
                .line = tok_line,
                .hash = hashSlice32(slice),
            };
            count += 1;
            continue;
        }

        // Private class identifier `#field`
        if (c == '#' and pos + 1 < src.len and isIdentStart(src[pos + 1])) {
            pos += 2;
            while (pos < src.len and isIdentCont(src[pos])) : (pos += 1) {}
            const slice = src[start..pos];
            out[count] = .{
                .kind = .private_ident,
                .had_newline_before = had_nl,
                .start = @intCast(start),
                .len = @intCast(@min(slice.len, 65535)),
                .line = tok_line,
                .hash = hashSlice32(slice),
            };
            count += 1;
            continue;
        }

        // Identifier or keyword
        if (isIdentStart(c)) {
            pos += 1;
            while (pos < src.len and isIdentCont(src[pos])) : (pos += 1) {}
            const slice = src[start..pos];
            out[count] = .{
                .kind = classifyKeyword(slice),
                .had_newline_before = had_nl,
                .start = @intCast(start),
                .len = @intCast(@min(slice.len, 65535)),
                .line = tok_line,
                .hash = hashSlice32(slice),
            };
            count += 1;
            continue;
        }

        // Number literal
        if ((c >= '0' and c <= '9') or (c == '.' and pos + 1 < src.len and src[pos + 1] >= '0' and src[pos + 1] <= '9')) {
            if (c == '0' and pos + 1 < src.len and (src[pos + 1] == 'x' or src[pos + 1] == 'X' or src[pos + 1] == 'b' or src[pos + 1] == 'B' or src[pos + 1] == 'o' or src[pos + 1] == 'O')) {
                pos += 2;
                while (pos < src.len and (isIdentCont(src[pos]) or src[pos] == '_')) : (pos += 1) {}
            } else {
                while (pos < src.len and ((src[pos] >= '0' and src[pos] <= '9') or src[pos] == '_')) : (pos += 1) {}
                if (pos < src.len and src[pos] == '.') {
                    pos += 1;
                    while (pos < src.len and ((src[pos] >= '0' and src[pos] <= '9') or src[pos] == '_')) : (pos += 1) {}
                }
                if (pos < src.len and (src[pos] == 'e' or src[pos] == 'E')) {
                    pos += 1;
                    if (pos < src.len and (src[pos] == '+' or src[pos] == '-')) pos += 1;
                    while (pos < src.len and ((src[pos] >= '0' and src[pos] <= '9') or src[pos] == '_')) : (pos += 1) {}
                }
                if (pos < src.len and src[pos] == 'n') pos += 1; // BigInt suffix
            }
            const slice = src[start..pos];
            out[count] = .{
                .kind = .number,
                .had_newline_before = had_nl,
                .start = @intCast(start),
                .len = @intCast(@min(slice.len, 65535)),
                .line = tok_line,
                .hash = hashSlice32(slice),
            };
            count += 1;
            continue;
        }

        // String literal ('...' or "...")
        if (c == '\'' or c == '"') {
            const quote = c;
            pos += 1;
            while (pos < src.len) {
                if (src[pos] == '\\' and pos + 1 < src.len) {
                    pos += 2;
                    continue;
                }
                if (src[pos] == quote) {
                    pos += 1;
                    break;
                }
                if (src[pos] == '\n') line +%= 1;
                pos += 1;
            }
            const slice = src[start..pos];
            out[count] = .{
                .kind = .string,
                .had_newline_before = had_nl,
                .start = @intCast(start),
                .len = @intCast(@min(slice.len, 65535)),
                .line = tok_line,
                .hash = hashSlice32(slice),
            };
            count += 1;
            continue;
        }

        // Punctuators
        pos += 1;
        const next1: u8 = if (pos < src.len) src[pos] else 0;
        const next2: u8 = if (pos + 1 < src.len) src[pos + 1] else 0;
        const kind: TokKind = switch (c) {
            '(' => .lparen,
            ')' => .rparen,
            '[' => .lbracket,
            ']' => .rbracket,
            '{' => blk: {
                brace_depth += 1;
                break :blk .lbrace;
            },
            '}' => blk: {
                if (brace_depth > 0) brace_depth -= 1;
                break :blk .rbrace;
            },
            ';' => .semi,
            ',' => .comma,
            ':' => .colon,
            '~' => .tilde,
            '.' => blk: {
                if (next1 == '.' and next2 == '.') {
                    pos += 2;
                    break :blk .ellipsis;
                }
                break :blk .dot;
            },
            '?' => blk: {
                if (next1 == '?') {
                    pos += 1;
                    if (pos < src.len and src[pos] == '=') {
                        pos += 1;
                        break :blk .nullish_eq;
                    }
                    break :blk .nullish;
                }
                if (next1 == '.' and !(next2 >= '0' and next2 <= '9')) {
                    pos += 1;
                    break :blk .question_dot;
                }
                break :blk .question;
            },
            '+' => blk: {
                if (next1 == '+') {
                    pos += 1;
                    break :blk .plus_plus;
                }
                if (next1 == '=') {
                    pos += 1;
                    break :blk .plus_eq;
                }
                break :blk .plus;
            },
            '-' => blk: {
                if (next1 == '-') {
                    pos += 1;
                    break :blk .minus_minus;
                }
                if (next1 == '=') {
                    pos += 1;
                    break :blk .minus_eq;
                }
                break :blk .minus;
            },
            '*' => blk: {
                if (next1 == '*') {
                    pos += 1;
                    if (pos < src.len and src[pos] == '=') {
                        pos += 1;
                        break :blk .star_star_eq;
                    }
                    break :blk .star_star;
                }
                if (next1 == '=') {
                    pos += 1;
                    break :blk .star_eq;
                }
                break :blk .star;
            },
            '/' => blk: {
                if (next1 == '=') {
                    pos += 1;
                    break :blk .slash_eq;
                }
                break :blk .slash;
            },
            '%' => blk: {
                if (next1 == '=') {
                    pos += 1;
                    break :blk .percent_eq;
                }
                break :blk .percent;
            },
            '^' => blk: {
                if (next1 == '=') {
                    pos += 1;
                    break :blk .caret_eq;
                }
                break :blk .caret;
            },
            '&' => blk: {
                if (next1 == '&') {
                    pos += 1;
                    if (pos < src.len and src[pos] == '=') {
                        pos += 1;
                        break :blk .and_and_eq;
                    }
                    break :blk .and_and;
                }
                if (next1 == '=') {
                    pos += 1;
                    break :blk .amp_eq;
                }
                break :blk .amp;
            },
            '|' => blk: {
                if (next1 == '|') {
                    pos += 1;
                    if (pos < src.len and src[pos] == '=') {
                        pos += 1;
                        break :blk .or_or_eq;
                    }
                    break :blk .or_or;
                }
                if (next1 == '=') {
                    pos += 1;
                    break :blk .pipe_eq;
                }
                break :blk .pipe;
            },
            '=' => blk: {
                if (next1 == '>') {
                    pos += 1;
                    break :blk .arrow;
                }
                if (next1 == '=') {
                    pos += 1;
                    if (pos < src.len and src[pos] == '=') {
                        pos += 1;
                        break :blk .eq_eq_eq;
                    }
                    break :blk .eq_eq;
                }
                break :blk .eq;
            },
            '!' => blk: {
                if (next1 == '=') {
                    pos += 1;
                    if (pos < src.len and src[pos] == '=') {
                        pos += 1;
                        break :blk .not_eq_eq;
                    }
                    break :blk .not_eq;
                }
                break :blk .bang;
            },
            '<' => blk: {
                if (next1 == '<') {
                    pos += 1;
                    if (pos < src.len and src[pos] == '=') {
                        pos += 1;
                        break :blk .shl_eq;
                    }
                    break :blk .shl;
                }
                if (next1 == '=') {
                    pos += 1;
                    break :blk .le;
                }
                break :blk .lt;
            },
            '>' => blk: {
                if (next1 == '>') {
                    pos += 1;
                    if (pos < src.len and src[pos] == '>') {
                        pos += 1;
                        if (pos < src.len and src[pos] == '=') {
                            pos += 1;
                            break :blk .ushr_eq;
                        }
                        break :blk .ushr;
                    }
                    if (pos < src.len and src[pos] == '=') {
                        pos += 1;
                        break :blk .shr_eq;
                    }
                    break :blk .shr;
                }
                if (next1 == '=') {
                    pos += 1;
                    break :blk .ge;
                }
                break :blk .gt;
            },
            else => .semi,
        };

        out[count] = .{
            .kind = kind,
            .had_newline_before = had_nl,
            .start = @intCast(start),
            .len = @intCast(pos - start),
            .line = tok_line,
            .hash = 0,
        };
        count += 1;
    }

    out[count] = .{
        .kind = .eof,
        .had_newline_before = true,
        .start = @intCast(pos),
        .len = 0,
        .line = line,
        .hash = 0,
    };
    return count;
}
