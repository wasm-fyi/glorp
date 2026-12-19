const std = @import("std");
const tok = @import("tokenizer.zig");

pub const CharSet = struct {
    bits: [4]u64 = .{ 0, 0, 0, 0 }, // 256-bit ASCII/byte bitmap

    pub fn add(self: *CharSet, b: u8) void {
        self.bits[b >> 6] |= (@as(u64, 1) << @intCast(b & 63));
    }

    pub fn addRange(self: *CharSet, lo: u8, hi: u8) void {
        var c: u16 = lo;
        while (c <= hi) : (c += 1) {
            self.add(@intCast(c));
        }
    }

    pub fn contains(self: CharSet, b: u8) bool {
        return (self.bits[b >> 6] & (@as(u64, 1) << @intCast(b & 63))) != 0;
    }

    pub fn invert(self: *CharSet) void {
        for (0..4) |i| {
            self.bits[i] = ~self.bits[i];
        }
    }
};

pub const RegexAtom = union(enum) {
    literal: u8,
    any_non_delim,
    any,
    charset: CharSet,
    group: []const RegexBranch,
};

pub const RegexNode = struct {
    atom: RegexAtom,
    min: u16 = 1,
    max: u16 = 1, // 0xFFFF = unbounded
};

pub const RegexBranch = struct {
    nodes: []const RegexNode,
};

pub const CompiledPart = struct {
    part: tok.Part,
    regex: ?[]const RegexBranch = null,
};

pub const ComponentKind = enum(u8) {
    protocol = 0,
    username = 1,
    password = 2,
    hostname = 3,
    port = 4,
    pathname = 5,
    search = 6,
    hash = 7,
};

pub fn optionsForComponent(kind: ComponentKind, ignore_case: bool) tok.ComponentOptions {
    return switch (kind) {
        .hostname => .{ .delimiter = '.', .prefix = '.', .ignore_case = ignore_case },
        .pathname => .{ .delimiter = '/', .prefix = '/', .ignore_case = ignore_case },
        else => .{ .delimiter = null, .prefix = null, .ignore_case = ignore_case },
    };
}

pub const CompiledComponent = struct {
    kind: ComponentKind,
    options: tok.ComponentOptions,
    parts: []const CompiledPart,
    has_only_fixed_or_wild: bool,
};

pub const URLPatternInit = struct {
    protocol: ?[]const u8 = null,
    username: ?[]const u8 = null,
    password: ?[]const u8 = null,
    hostname: ?[]const u8 = null,
    port: ?[]const u8 = null,
    pathname: ?[]const u8 = null,
    search: ?[]const u8 = null,
    hash: ?[]const u8 = null,
    base_url: ?[]const u8 = null,
};

pub const CompiledURLPattern = struct {
    components: [8]CompiledComponent,
    ignore_case: bool,
};

fn parseCharClass(src: []const u8, pos: *usize) !CharSet {
    var cs = CharSet{};
    var neg = false;
    if (pos.* < src.len and src[pos.*] == '^') {
        neg = true;
        pos.* += 1;
    }
    var first = true;
    while (pos.* < src.len) {
        const c = src[pos.*];
        if (c == ']' and !first) {
            pos.* += 1;
            if (neg) cs.invert();
            return cs;
        }
        first = false;
        const ch = try readClassChar(src, pos, &cs);
        if (ch) |lo| {
            if (pos.* + 1 < src.len and src[pos.*] == '-' and src[pos.* + 1] != ']') {
                pos.* += 1;
                if (try readClassChar(src, pos, &cs)) |hi| {
                    if (lo <= hi) cs.addRange(lo, hi);
                }
            } else {
                cs.add(lo);
            }
        }
    }
    return error.UnclosedCharClass;
}

fn addShorthand(cs: *CharSet, code: u8) void {
    switch (code) {
        'd' => cs.addRange('0', '9'),
        'D' => {
            var tmp = CharSet{};
            tmp.addRange('0', '9');
            tmp.invert();
            for (0..4) |i| cs.bits[i] |= tmp.bits[i];
        },
        'w' => {
            cs.addRange('a', 'z');
            cs.addRange('A', 'Z');
            cs.addRange('0', '9');
            cs.add('_');
        },
        's' => {
            cs.add(' ');
            cs.add('\t');
            cs.add('\n');
            cs.add('\r');
        },
        else => cs.add(code),
    }
}

fn readClassChar(src: []const u8, pos: *usize, cs: *CharSet) !?u8 {
    if (pos.* >= src.len) return error.UnclosedCharClass;
    const c = src[pos.*];
    pos.* += 1;
    if (c == '\\') {
        if (pos.* >= src.len) return error.InvalidEscape;
        const esc = src[pos.*];
        pos.* += 1;
        if (esc == 'd' or esc == 'D' or esc == 'w' or esc == 's') {
            addShorthand(cs, esc);
            return null;
        }
        return esc;
    }
    return c;
}

fn parseRegexBranches(allocator: std.mem.Allocator, src: []const u8, pos: *usize) anyerror![]const RegexBranch {
    var branches: std.ArrayListUnmanaged(RegexBranch) = .empty;
    var nodes: std.ArrayListUnmanaged(RegexNode) = .empty;

    while (pos.* < src.len) {
        const c = src[pos.*];
        if (c == ')') {
            pos.* += 1;
            break;
        }
        if (c == '|') {
            pos.* += 1;
            try branches.append(allocator, .{ .nodes = try nodes.toOwnedSlice(allocator) });
            nodes = .empty;
            continue;
        }

        var atom: RegexAtom = undefined;
        if (c == '(') {
            pos.* += 1;
            if (pos.* + 1 < src.len and src[pos.*] == '?' and src[pos.* + 1] == ':') {
                pos.* += 2;
            }
            const sub = try parseRegexBranches(allocator, src, pos);
            atom = .{ .group = sub };
        } else if (c == '[') {
            pos.* += 1;
            const cs = try parseCharClass(src, pos);
            atom = .{ .charset = cs };
        } else if (c == '.') {
            pos.* += 1;
            atom = .any;
        } else if (c == '\\') {
            pos.* += 1;
            if (pos.* >= src.len) return error.InvalidEscape;
            const esc = src[pos.*];
            pos.* += 1;
            if (esc == 'd' or esc == 'D' or esc == 'w' or esc == 's') {
                var cs = CharSet{};
                addShorthand(&cs, esc);
                atom = .{ .charset = cs };
            } else {
                atom = .{ .literal = esc };
            }
        } else {
            pos.* += 1;
            atom = .{ .literal = c };
        }

        var min: u16 = 1;
        var max: u16 = 1;
        if (pos.* < src.len) {
            const q = src[pos.*];
            if (q == '*') {
                min = 0;
                max = 0xFFFF;
                pos.* += 1;
            } else if (q == '+') {
                min = 1;
                max = 0xFFFF;
                pos.* += 1;
            } else if (q == '?') {
                min = 0;
                max = 1;
                pos.* += 1;
            } else if (q == '{') {
                pos.* += 1;
                var n1: u16 = 0;
                while (pos.* < src.len and src[pos.*] >= '0' and src[pos.*] <= '9') {
                    n1 = n1 * 10 + (src[pos.*] - '0');
                    pos.* += 1;
                }
                min = n1;
                if (pos.* < src.len and src[pos.*] == ',') {
                    pos.* += 1;
                    if (pos.* < src.len and src[pos.*] == '}') {
                        max = 0xFFFF;
                    } else {
                        var n2: u16 = 0;
                        while (pos.* < src.len and src[pos.*] >= '0' and src[pos.*] <= '9') {
                            n2 = n2 * 10 + (src[pos.*] - '0');
                            pos.* += 1;
                        }
                        max = n2;
                    }
                } else {
                    max = n1;
                }
                if (pos.* < src.len and src[pos.*] == '}') pos.* += 1;
            }
        }
        try nodes.append(allocator, .{ .atom = atom, .min = min, .max = max });
    }

    try branches.append(allocator, .{ .nodes = try nodes.toOwnedSlice(allocator) });
    return branches.toOwnedSlice(allocator);
}

pub fn compileComponent(
    allocator: std.mem.Allocator,
    kind: ComponentKind,
    pattern: []const u8,
    ignore_case: bool,
) !CompiledComponent {
    const opts = optionsForComponent(kind, ignore_case);
    const raw_parts = try tok.parsePatternParts(allocator, pattern, opts);
    var compiled: std.ArrayListUnmanaged(CompiledPart) = .empty;
    var only_fixed_wild = true;

    for (raw_parts) |p| {
        if (p.kind == .regexp) {
            only_fixed_wild = false;
            var pos: usize = 0;
            const branches = try parseRegexBranches(allocator, p.value, &pos);
            try compiled.append(allocator, .{ .part = p, .regex = branches });
        } else {
            try compiled.append(allocator, .{ .part = p, .regex = null });
        }
    }

    return .{
        .kind = kind,
        .options = opts,
        .parts = try compiled.toOwnedSlice(allocator),
        .has_only_fixed_or_wild = only_fixed_wild,
    };
}

pub const SplitUrl = struct {
    protocol: []const u8 = "",
    username: []const u8 = "",
    password: []const u8 = "",
    hostname: []const u8 = "",
    port: []const u8 = "",
    pathname: []const u8 = "",
    search: []const u8 = "",
    hash: []const u8 = "",
};

// SIMD128 delimiter finder for fast URL component splitting
pub fn simdIndexOfAny(haystack: []const u8, needles: []const u8) ?usize {
    var i: usize = 0;
    while (i + 16 <= haystack.len) : (i += 16) {
        const blk: @Vector(16, u8) = haystack[i..][0..16].*;
        var hit: @Vector(16, bool) = @splat(false);
        for (needles) |nd| {
            const vnd: @Vector(16, u8) = @splat(nd);
            hit = hit | (blk == vnd);
        }
        const mask = @as(u16, @bitCast(hit));
        if (mask != 0) {
            return i + @ctz(mask);
        }
    }
    while (i < haystack.len) : (i += 1) {
        for (needles) |nd| {
            if (haystack[i] == nd) return i;
        }
    }
    return null;
}

pub fn splitUrl(url: []const u8) SplitUrl {
    var res = SplitUrl{};
    var rest = url;

    // Extract hash (#...)
    if (simdIndexOfAny(rest, "#")) |hash_idx| {
        res.hash = rest[hash_idx + 1 ..];
        rest = rest[0..hash_idx];
    }
    // Extract search (?...)
    if (simdIndexOfAny(rest, "?")) |q_idx| {
        res.search = rest[q_idx + 1 ..];
        rest = rest[0..q_idx];
    }
    // Extract protocol (scheme://)
    if (std.mem.indexOf(u8, rest, "://")) |proto_idx| {
        res.protocol = rest[0..proto_idx];
        rest = rest[proto_idx + 3 ..];
    }
    // Extract pathname (/...)
    if (simdIndexOfAny(rest, "/")) |slash_idx| {
        res.pathname = rest[slash_idx..];
        rest = rest[0..slash_idx];
    } else {
        res.pathname = "/";
    }
    // Extract userinfo (@)
    if (simdIndexOfAny(rest, "@")) |at_idx| {
        const userinfo = rest[0..at_idx];
        rest = rest[at_idx + 1 ..];
        if (simdIndexOfAny(userinfo, ":")) |colon_idx| {
            res.username = userinfo[0..colon_idx];
            res.password = userinfo[colon_idx + 1 ..];
        } else {
            res.username = userinfo;
        }
    }
    // Extract host:port
    if (rest.len > 0 and rest[0] == '[') {
        if (std.mem.indexOfScalar(u8, rest, ']')) |rb| {
            res.hostname = rest[0 .. rb + 1];
            if (rb + 1 < rest.len and rest[rb + 1] == ':') {
                res.port = rest[rb + 2 ..];
            }
        } else {
            res.hostname = rest;
        }
    } else if (simdIndexOfAny(rest, ":")) |colon_idx| {
        res.hostname = rest[0..colon_idx];
        res.port = rest[colon_idx + 1 ..];
    } else {
        res.hostname = rest;
    }
    return res;
}

/// Parses a WHATWG URLPattern constructor string (such as `https://*.example.com:8443/v:ver/*?q=*#sec*`)
/// or resolves an `URLPatternInit` dictionary against optional `base_url`.
pub fn compilePatternInit(
    allocator: std.mem.Allocator,
    init: URLPatternInit,
    ignore_case: bool,
) !CompiledURLPattern {
    var base = SplitUrl{};
    if (init.base_url) |bu| {
        base = splitUrl(bu);
    }

    const p_proto = init.protocol orelse (if (init.base_url != null) base.protocol else "*");
    const p_user = init.username orelse (if (init.base_url != null and init.protocol == null) base.username else "*");
    const p_pass = init.password orelse (if (init.base_url != null and init.protocol == null) base.password else "*");
    const p_host = init.hostname orelse (if (init.base_url != null and init.protocol == null) base.hostname else "*");
    const p_port = init.port orelse (if (init.base_url != null and init.protocol == null) base.port else "*");
    const p_path = init.pathname orelse (if (init.base_url != null and init.protocol == null and init.hostname == null) base.pathname else "*");
    const p_search = init.search orelse "*";
    const p_hash = init.hash orelse "*";

    return .{
        .ignore_case = ignore_case,
        .components = .{
            try compileComponent(allocator, .protocol, p_proto, true),
            try compileComponent(allocator, .username, p_user, ignore_case),
            try compileComponent(allocator, .password, p_pass, ignore_case),
            try compileComponent(allocator, .hostname, p_host, true),
            try compileComponent(allocator, .port, p_port, ignore_case),
            try compileComponent(allocator, .pathname, p_path, ignore_case),
            try compileComponent(allocator, .search, p_search, ignore_case),
            try compileComponent(allocator, .hash, p_hash, ignore_case),
        },
    };
}

pub fn compilePatternString(
    allocator: std.mem.Allocator,
    pattern_str: []const u8,
    base_url: ?[]const u8,
    ignore_case: bool,
) !CompiledURLPattern {
    // Split pattern string carefully outside (...) regex groups and {...} braces
    var rest = pattern_str;
    var hash_p: ?[]const u8 = null;
    var search_p: ?[]const u8 = null;
    var proto_p: ?[]const u8 = null;
    var user_p: ?[]const u8 = null;
    var pass_p: ?[]const u8 = null;
    var host_p: ?[]const u8 = null;
    var port_p: ?[]const u8 = null;
    var path_p: ?[]const u8 = null;

    if (findTopLevelChar(rest, '#', 0)) |hi| {
        hash_p = rest[hi + 1 ..];
        rest = rest[0..hi];
    }
    if (findTopLevelQuery(rest)) |qi| {
        search_p = rest[qi + 1 ..];
        rest = rest[0..qi];
    }
    if (std.mem.indexOf(u8, rest, "://")) |pi| {
        proto_p = rest[0..pi];
        rest = rest[pi + 3 ..];
        if (findTopLevelChar(rest, '/', 0)) |si| {
            path_p = rest[si..];
            rest = rest[0..si];
        } else {
            path_p = "/*";
        }
        if (findTopLevelChar(rest, '@', 0)) |ai| {
            const ui = rest[0..ai];
            rest = rest[ai + 1 ..];
            if (findUserinfoColon(ui)) |ci| {
                user_p = ui[0..ci];
                pass_p = ui[ci + 1 ..];
            } else {
                user_p = ui;
            }
        }
        if (findTopLevelHostColon(rest)) |ci| {
            host_p = rest[0..ci];
            port_p = rest[ci + 1 ..];
        } else {
            host_p = rest;
        }
        if (port_p == null) port_p = "";
        if (user_p == null) user_p = "*";
        if (pass_p == null) pass_p = "*";
    } else {
        // Relative pattern against base_url
        path_p = rest;
    }

    return compilePatternInit(allocator, .{
        .protocol = proto_p,
        .username = user_p,
        .password = pass_p,
        .hostname = host_p,
        .port = port_p,
        .pathname = path_p,
        .search = search_p orelse "*",
        .hash = hash_p orelse "*",
        .base_url = base_url,
    }, ignore_case);
}

fn findUserinfoColon(ui: []const u8) ?usize {
    var paren: usize = 0;
    var brace: usize = 0;
    var i: usize = 0;
    while (i < ui.len) : (i += 1) {
        const c = ui[i];
        if (c == '\\') {
            i += 1;
            continue;
        }
        if (c == '(') paren += 1 else if (c == ')' and paren > 0) paren -= 1 else if (c == '{') brace += 1 else if (c == '}' and brace > 0) brace -= 1 else if (paren == 0 and brace == 0 and c == ':') {
            // Skip leading `:name` group prefix if at start
            if (i == 0) continue;
            return i;
        }
    }
    return null;
}

fn findTopLevelChar(s: []const u8, ch: u8, start: usize) ?usize {
    var paren: usize = 0;
    var brace: usize = 0;
    var i = start;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '\\') {
            i += 1;
            continue;
        }
        if (c == '(') paren += 1 else if (c == ')' and paren > 0) paren -= 1 else if (c == '{') brace += 1 else if (c == '}' and brace > 0) brace -= 1 else if (paren == 0 and brace == 0 and c == ch) return i;
    }
    return null;
}

fn findTopLevelQuery(s: []const u8) ?usize {
    var paren: usize = 0;
    var brace: usize = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '\\') {
            i += 1;
            continue;
        }
        if (c == '(') paren += 1 else if (c == ')' and paren > 0) paren -= 1 else if (c == '{') brace += 1 else if (c == '}' and brace > 0) brace -= 1 else if (paren == 0 and brace == 0 and c == '?') {
            // `?` after a group or token might be an optional modifier if at end of segment,
            // whereas query separator is followed by key/wildcard or precedes `#`/end after pathname.
            // If preceded by `/` or `)` or `}` or word char when already inside pathname: treat as search separator only if there's a `=` or `&` or `*` or another `?`?
            // Standard heuristic for URLPattern string shorthand: `\` escapes modifier; unescaped `?` starts search unless escaped or followed by `/` or end?
            // Actually in WHATWG URLPattern: unescaped `?` starts search component unless inside `(...)` or `{...}`? Wait: in `/users/:id?`, `?` is optional modifier if right after `:id`? No, in URLPattern `{/users/:id}?` uses braces, whereas `?foo=bar` starts search!
            if (i + 1 < s.len and s[i + 1] != '/' and s[i + 1] != ':') return i;
            if (i > 0 and s[i - 1] == '/') return i;
        }
    }
    return null;
}

fn findTopLevelHostColon(s: []const u8) ?usize {
    var paren: usize = 0;
    var brace: usize = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '\\') {
            i += 1;
            continue;
        }
        if (c == '(') paren += 1 else if (c == ')' and paren > 0) paren -= 1 else if (c == '{') brace += 1 else if (c == '}' and brace > 0) brace -= 1 else if (paren == 0 and brace == 0 and c == ':') {
            // Check if followed by digits or `*` or `(` (port), not `:name` inside host unless `{...}`
            if (i + 1 < s.len and ((s[i + 1] >= '0' and s[i + 1] <= '9') or s[i + 1] == '*')) return i;
        }
    }
    return null;
}
