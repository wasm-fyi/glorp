const std = @import("std");
const tok = @import("tokenizer.zig");
const comp = @import("compiler.zig");

pub const Capture = struct {
    component: comp.ComponentKind,
    name: []const u8,
    value: []const u8,
};

pub const ExecResult = struct {
    matched: bool,
    captures: []const Capture,
};

inline fn eqChar(a: u8, b: u8, ignore_case: bool) bool {
    if (a == b) return true;
    if (!ignore_case) return false;
    return std.ascii.toLower(a) == std.ascii.toLower(b);
}

// SIMD128 prefix literal check
fn matchLiteral(input: []const u8, pos: usize, lit: []const u8, ignore_case: bool) bool {
    if (pos + lit.len > input.len) return false;
    if (!ignore_case and lit.len >= 16) {
        var i: usize = 0;
        while (i + 16 <= lit.len) : (i += 16) {
            const va: @Vector(16, u8) = input[pos + i ..][0..16].*;
            const vb: @Vector(16, u8) = lit[i..][0..16].*;
            if (!@reduce(.And, va == vb)) return false;
        }
        while (i < lit.len) : (i += 1) {
            if (input[pos + i] != lit[i]) return false;
        }
        return true;
    }
    for (0..lit.len) |i| {
        if (!eqChar(input[pos + i], lit[i], ignore_case)) return false;
    }
    return true;
}

fn matchRegexAtom(atom: comp.RegexAtom, c: u8, ignore_case: bool) bool {
    return switch (atom) {
        .literal => |lit| eqChar(c, lit, ignore_case),
        .any => true,
        .any_non_delim => true,
        .charset => |cs| if (ignore_case) cs.contains(c) or cs.contains(std.ascii.toLower(c)) or cs.contains(std.ascii.toUpper(c)) else cs.contains(c),
        .group => false,
    };
}

// Backtracking regex matcher returning all valid end positions from `start`
fn matchRegexBranchesAt(
    branches: []const comp.RegexBranch,
    input: []const u8,
    pos: usize,
    ignore_case: bool,
    out_ends: *std.ArrayListUnmanaged(usize),
    allocator: std.mem.Allocator,
) !void {
    for (branches) |br| {
        try matchRegexNodes(br.nodes, 0, input, pos, ignore_case, out_ends, allocator);
    }
}

fn matchRegexNodes(
    nodes: []const comp.RegexNode,
    ni: usize,
    input: []const u8,
    pos: usize,
    ignore_case: bool,
    out_ends: *std.ArrayListUnmanaged(usize),
    allocator: std.mem.Allocator,
) anyerror!void {
    if (ni == nodes.len) {
        try out_ends.append(allocator, pos);
        return;
    }
    const node = nodes[ni];
    switch (node.atom) {
        .group => |sub| {
            // 0 repetitions if min == 0
            if (node.min == 0) {
                try matchRegexNodes(nodes, ni + 1, input, pos, ignore_case, out_ends, allocator);
            }
            var sub_ends: std.ArrayListUnmanaged(usize) = .empty;
            try matchRegexBranchesAt(sub, input, pos, ignore_case, &sub_ends, allocator);
            for (sub_ends.items) |ep| {
                if (node.max > 1 and ep > pos) {
                    // Try greedy repeat on group
                    var rep_ends: std.ArrayListUnmanaged(usize) = .empty;
                    try matchRegexNodes(nodes[ni..ni+1], 0, input, ep, ignore_case, &rep_ends, allocator);
                    for (rep_ends.items) |re| {
                        try matchRegexNodes(nodes, ni + 1, input, re, ignore_case, out_ends, allocator);
                    }
                }
                try matchRegexNodes(nodes, ni + 1, input, ep, ignore_case, out_ends, allocator);
            }
        },
        else => {
            // Collect greedy counts from max down to min
            var cur = pos;
            var count: u16 = 0;
            var positions: std.ArrayListUnmanaged(usize) = .empty;
            if (node.min == 0) {
                try positions.append(allocator, cur);
            }
            while (count < node.max and cur < input.len) {
                if (!matchRegexAtom(node.atom, input[cur], ignore_case)) break;
                cur += 1;
                count += 1;
                if (count >= node.min) {
                    try positions.append(allocator, cur);
                }
            }
            // Greedy order: longest match first
            var idx = positions.items.len;
            while (idx > 0) {
                idx -= 1;
                try matchRegexNodes(nodes, ni + 1, input, positions.items[idx], ignore_case, out_ends, allocator);
            }
        },
    }
}

fn matchParts(
    allocator: std.mem.Allocator,
    cc: comp.CompiledComponent,
    pi: usize,
    input: []const u8,
    pos: usize,
    captures: *std.ArrayListUnmanaged(Capture),
) anyerror!bool {
    if (pi == cc.parts.len) {
        return pos == input.len;
    }
    const cp = cc.parts[pi];
    const p = cp.part;
    const ig = cc.options.ignore_case;

    if (p.kind == .fixed_text and p.modifier == .none and p.prefix.len == 0 and p.suffix.len == 0) {
        if (!matchLiteral(input, pos, p.value, ig)) return false;
        return matchParts(allocator, cc, pi + 1, input, pos + p.value.len, captures);
    }

    // Check optional / repeatable modifiers
    const allow_zero = p.modifier == .optional or p.modifier == .zero_or_more;
    const allow_repeat = p.modifier == .zero_or_more or p.modifier == .one_or_more;

    // Try matching 1 or more occurrences of (prefix + body + suffix)
    const saved_len = captures.items.len;
    if (try matchGroupOccurrences(allocator, cc, pi, input, pos, allow_repeat, true, captures, pos)) {
        return true;
    }
    captures.items.len = saved_len;

    if (allow_zero) {
        // Optional / zero_or_more skipped -> push empty or omit? WHATWG pushes undefined/omits; we omit uncaptured optional
        return matchParts(allocator, cc, pi + 1, input, pos, captures);
    }
    return false;
}

fn matchGroupOccurrences(
    allocator: std.mem.Allocator,
    cc: comp.CompiledComponent,
    pi: usize,
    input: []const u8,
    pos: usize,
    allow_repeat: bool,
    is_first: bool,
    captures: *std.ArrayListUnmanaged(Capture),
    group_start: usize,
) anyerror!bool {
    const cp = cc.parts[pi];
    const p = cp.part;
    const ig = cc.options.ignore_case;

    if (!matchLiteral(input, pos, p.prefix, ig)) return false;
    const body_start = pos + p.prefix.len;

    if (p.kind == .segment_wildcard) {
        // Segment wildcard matches up to next delimiter (or end of input)
        var max_end = body_start;
        while (max_end < input.len) : (max_end += 1) {
            if (cc.options.delimiter) |delim| {
                if (input[max_end] == delim) break;
            }
        }
        // Must match at least 1 char for segment_wildcard
        var end = max_end;
        while (end > body_start) : (end -= 1) {
            if (!matchLiteral(input, end, p.suffix, ig)) continue;
            const after = end + p.suffix.len;
            const cap_val = if (is_first) input[body_start..end] else input[group_start..end];
            if (allow_repeat and after < input.len) {
                const saved = captures.items.len;
                const next_group_start = if (is_first) body_start else group_start;
                if (try matchGroupOccurrences(allocator, cc, pi, input, after, true, false, captures, next_group_start)) {
                    return true;
                }
                captures.items.len = saved;
            }
            const saved = captures.items.len;
            try captures.append(allocator, .{ .component = cc.kind, .name = p.name, .value = cap_val });
            if (try matchParts(allocator, cc, pi + 1, input, after, captures)) return true;
            captures.items.len = saved;
        }
        return false;
    }

    if (p.kind == .full_wildcard) {
        // Full wildcard matches 0..rest of input (greedy)
        var end = input.len;
        while (true) {
            if (matchLiteral(input, end, p.suffix, ig)) {
                const after = end + p.suffix.len;
                const cap_val = if (is_first) input[body_start..end] else input[group_start..end];
                const saved = captures.items.len;
                try captures.append(allocator, .{ .component = cc.kind, .name = p.name, .value = cap_val });
                if (try matchParts(allocator, cc, pi + 1, input, after, captures)) return true;
                captures.items.len = saved;
            }
            if (end == body_start) break;
            end -= 1;
        }
        return false;
    }

    if (p.kind == .regexp) {
        const branches = cp.regex orelse return false;
        var ends: std.ArrayListUnmanaged(usize) = .empty;
        try matchRegexBranchesAt(branches, input, body_start, ig, &ends, allocator);
        for (ends.items) |end| {
            if (!matchLiteral(input, end, p.suffix, ig)) continue;
            const after = end + p.suffix.len;
            const cap_val = if (is_first) input[body_start..end] else input[group_start..end];
            if (allow_repeat and after > pos and after < input.len) {
                const saved = captures.items.len;
                const next_group_start = if (is_first) body_start else group_start;
                if (try matchGroupOccurrences(allocator, cc, pi, input, after, true, false, captures, next_group_start)) {
                    return true;
                }
                captures.items.len = saved;
            }
            const saved = captures.items.len;
            try captures.append(allocator, .{ .component = cc.kind, .name = p.name, .value = cap_val });
            if (try matchParts(allocator, cc, pi + 1, input, after, captures)) return true;
            captures.items.len = saved;
        }
        return false;
    }

    // Group wrapping only fixed_text (prefix + suffix)
    if (matchLiteral(input, body_start, p.suffix, ig)) {
        return matchParts(allocator, cc, pi + 1, input, body_start + p.suffix.len, captures);
    }
    return false;
}

pub fn execComponent(
    allocator: std.mem.Allocator,
    cc: comp.CompiledComponent,
    input: []const u8,
    captures: *std.ArrayListUnmanaged(Capture),
) !bool {
    return matchParts(allocator, cc, 0, input, 0, captures);
}

pub fn execUrl(
    allocator: std.mem.Allocator,
    pat: comp.CompiledURLPattern,
    url_str: []const u8,
) !ExecResult {
    const s = comp.splitUrl(url_str);
    const inputs = [8][]const u8{
        s.protocol,
        s.username,
        s.password,
        s.hostname,
        s.port,
        s.pathname,
        s.search,
        s.hash,
    };
    var captures: std.ArrayListUnmanaged(Capture) = .empty;
    for (0..8) |i| {
        if (!(try execComponent(allocator, pat.components[i], inputs[i], &captures))) {
            return .{ .matched = false, .captures = &.{} };
        }
    }
    return .{ .matched = true, .captures = try captures.toOwnedSlice(allocator) };
}
