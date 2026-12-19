const std = @import("std");

pub const TokenKind = enum {
    open,
    close,
    regexp,
    name,
    char,
    escaped_char,
    other_modifier,
    asterisk,
    end,
};

pub const Token = struct {
    kind: TokenKind,
    index: usize,
    value: []const u8,
};

pub const PartKind = enum {
    fixed_text,
    regexp,
    segment_wildcard,
    full_wildcard,
};

pub const Modifier = enum {
    none,
    optional,
    zero_or_more,
    one_or_more,
};

pub const Part = struct {
    kind: PartKind,
    value: []const u8,
    modifier: Modifier,
    name: []const u8 = "",
    prefix: []const u8 = "",
    suffix: []const u8 = "",
};

pub const ComponentOptions = struct {
    delimiter: ?u8,
    prefix: ?u8,
    ignore_case: bool = false,
};

fn isIdentStart(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_' or c == '$';
}

fn isIdentPart(c: u8) bool {
    return isIdentStart(c) or (c >= '0' and c <= '9');
}

pub fn tokenize(allocator: std.mem.Allocator, input: []const u8) ![]Token {
    var tokens: std.ArrayListUnmanaged(Token) = .empty;
    var i: usize = 0;

    while (i < input.len) {
        const c = input[i];
        switch (c) {
            '*' => {
                try tokens.append(allocator, .{ .kind = .asterisk, .index = i, .value = input[i .. i + 1] });
                i += 1;
            },
            '+', '?' => {
                try tokens.append(allocator, .{ .kind = .other_modifier, .index = i, .value = input[i .. i + 1] });
                i += 1;
            },
            '\\' => {
                if (i + 1 >= input.len) return error.InvalidEscape;
                try tokens.append(allocator, .{ .kind = .escaped_char, .index = i, .value = input[i + 1 .. i + 2] });
                i += 2;
            },
            '{' => {
                try tokens.append(allocator, .{ .kind = .open, .index = i, .value = input[i .. i + 1] });
                i += 1;
            },
            '}' => {
                try tokens.append(allocator, .{ .kind = .close, .index = i, .value = input[i .. i + 1] });
                i += 1;
            },
            ':' => {
                var j = i + 1;
                if (j >= input.len or !isIdentStart(input[j])) return error.InvalidName;
                j += 1;
                while (j < input.len and isIdentPart(input[j])) {
                    j += 1;
                }
                try tokens.append(allocator, .{ .kind = .name, .index = i, .value = input[i + 1 .. j] });
                i = j;
            },
            '(' => {
                var depth: usize = 1;
                var j = i + 1;
                if (j < input.len and input[j] == '?') {
                    // allow non-capturing (?:...)
                    if (j + 1 >= input.len or input[j + 1] != ':') return error.InvalidGroup;
                }
                while (j < input.len) {
                    const rc = input[j];
                    if (rc == '\\') {
                        j += 2;
                        if (j > input.len) return error.UnclosedParen;
                        continue;
                    }
                    if (rc == ')') {
                        depth -= 1;
                        if (depth == 0) break;
                    } else if (rc == '(') {
                        depth += 1;
                    }
                    j += 1;
                }
                if (depth != 0) return error.UnclosedParen;
                try tokens.append(allocator, .{ .kind = .regexp, .index = i, .value = input[i + 1 .. j] });
                i = j + 1;
            },
            else => {
                try tokens.append(allocator, .{ .kind = .char, .index = i, .value = input[i .. i + 1] });
                i += 1;
            },
        }
    }

    try tokens.append(allocator, .{ .kind = .end, .index = i, .value = "" });
    return tokens.toOwnedSlice(allocator);
}

fn tryConsumeText(allocator: std.mem.Allocator, tokens: []const Token, idx: *usize) ![]const u8 {
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    while (idx.* < tokens.len) {
        const t = tokens[idx.*];
        if (t.kind == .char or t.kind == .escaped_char) {
            try buf.appendSlice(allocator, t.value);
            idx.* += 1;
        } else {
            break;
        }
    }
    return buf.toOwnedSlice(allocator);
}

fn tryConsumeModifier(tokens: []const Token, idx: *usize) Modifier {
    if (idx.* >= tokens.len) return .none;
    const t = tokens[idx.*];
    if (t.kind == .other_modifier) {
        idx.* += 1;
        return if (t.value[0] == '?') .optional else .one_or_more;
    }
    if (t.kind == .asterisk) {
        idx.* += 1;
        return .zero_or_more;
    }
    return .none;
}

pub fn parsePatternParts(
    allocator: std.mem.Allocator,
    pattern: []const u8,
    options: ComponentOptions,
) ![]Part {
    const tokens = try tokenize(allocator, pattern);
    var parts: std.ArrayListUnmanaged(Part) = .empty;
    var idx: usize = 0;
    var pending_fixed: std.ArrayListUnmanaged(u8) = .empty;
    var auto_name_idx: usize = 0;

    while (tokens[idx].kind != .end) {
        const t = tokens[idx];
        if (t.kind == .char or t.kind == .escaped_char) {
            try pending_fixed.appendSlice(allocator, t.value);
            idx += 1;
            continue;
        }

        var prefix: []const u8 = "";
        if (pending_fixed.items.len > 0) {
            if (options.prefix) |pfx| {
                const last = pending_fixed.items[pending_fixed.items.len - 1];
                if (last == pfx) {
                    prefix = try allocator.dupe(u8, &[_]u8{pfx});
                    pending_fixed.items.len -= 1;
                }
            }
            if (pending_fixed.items.len > 0) {
                try parts.append(allocator, .{
                    .kind = .fixed_text,
                    .value = try pending_fixed.toOwnedSlice(allocator),
                    .modifier = .none,
                });
                pending_fixed = .empty;
            }
        }

        if (t.kind == .open) {
            idx += 1;
            const grp_prefix = try tryConsumeText(allocator, tokens, &idx);
            const effective_prefix = if (grp_prefix.len > 0) grp_prefix else prefix;

            var name: []const u8 = "";
            var kind: PartKind = .fixed_text;
            var value: []const u8 = "";

            if (tokens[idx].kind == .name) {
                name = tokens[idx].value;
                idx += 1;
                if (tokens[idx].kind == .regexp) {
                    kind = .regexp;
                    value = tokens[idx].value;
                    idx += 1;
                } else {
                    kind = .segment_wildcard;
                }
            } else if (tokens[idx].kind == .regexp) {
                kind = .regexp;
                value = tokens[idx].value;
                name = try std.fmt.allocPrint(allocator, "{d}", .{auto_name_idx});
                auto_name_idx += 1;
                idx += 1;
            } else if (tokens[idx].kind == .asterisk) {
                kind = .full_wildcard;
                name = try std.fmt.allocPrint(allocator, "{d}", .{auto_name_idx});
                auto_name_idx += 1;
                idx += 1;
            } else {
                kind = .fixed_text;
            }

            const suffix = try tryConsumeText(allocator, tokens, &idx);
            if (tokens[idx].kind != .close) return error.MissingCloseBrace;
            idx += 1;

            const mod = tryConsumeModifier(tokens, &idx);
            if (kind == .fixed_text and mod == .none and effective_prefix.len == 0 and suffix.len == 0) {
                continue;
            }
            try parts.append(allocator, .{
                .kind = kind,
                .value = value,
                .modifier = mod,
                .name = name,
                .prefix = effective_prefix,
                .suffix = suffix,
            });
        } else if (t.kind == .name) {
            const name = t.value;
            idx += 1;
            var kind: PartKind = .segment_wildcard;
            var value: []const u8 = "";
            if (tokens[idx].kind == .regexp) {
                kind = .regexp;
                value = tokens[idx].value;
                idx += 1;
            }
            const mod = tryConsumeModifier(tokens, &idx);
            try parts.append(allocator, .{
                .kind = kind,
                .value = value,
                .modifier = mod,
                .name = name,
                .prefix = prefix,
                .suffix = "",
            });
        } else if (t.kind == .regexp) {
            const name = try std.fmt.allocPrint(allocator, "{d}", .{auto_name_idx});
            auto_name_idx += 1;
            idx += 1;
            const mod = tryConsumeModifier(tokens, &idx);
            try parts.append(allocator, .{
                .kind = .regexp,
                .value = t.value,
                .modifier = mod,
                .name = name,
                .prefix = prefix,
                .suffix = "",
            });
        } else if (t.kind == .asterisk) {
            const name = try std.fmt.allocPrint(allocator, "{d}", .{auto_name_idx});
            auto_name_idx += 1;
            idx += 1;
            const mod = tryConsumeModifier(tokens, &idx);
            try parts.append(allocator, .{
                .kind = .full_wildcard,
                .value = "",
                .modifier = mod,
                .name = name,
                .prefix = prefix,
                .suffix = "",
            });
        } else {
            return error.UnexpectedToken;
        }
    }

    if (pending_fixed.items.len > 0) {
        try parts.append(allocator, .{
            .kind = .fixed_text,
            .value = try pending_fixed.toOwnedSlice(allocator),
            .modifier = .none,
        });
    }

    return parts.toOwnedSlice(allocator);
}
