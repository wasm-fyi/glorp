const std = @import("std");

pub const MAX_CAPS = 10;

pub const AtomKind = enum {
    lit,
    any,
    class,
    bol,
    eol,
    save_open,
    save_close,
};

pub const Quantifier = enum {
    one,
    star, // *
};

pub const Node = struct {
    kind: AtomKind,
    quant: Quantifier = .one,
    ch: u8 = 0,
    group: u8 = 0,
    bitmap: [32]u8 = @splat(0),
};

pub const Regex = struct {
    nodes: []Node,
    num_groups: u8,
};

pub const Match = struct {
    matched: bool,
    starts: [MAX_CAPS]i32,
    ends: [MAX_CAPS]i32,
};

fn setBit(bm: *[32]u8, c: u8) void {
    bm[c >> 3] |= @as(u8, 1) << @intCast(c & 7);
}

fn hasBit(bm: *const [32]u8, c: u8) bool {
    return (bm[c >> 3] & (@as(u8, 1) << @intCast(c & 7))) != 0;
}

pub fn compile(alloc: std.mem.Allocator, pat: []const u8) !Regex {
    var nodes = std.ArrayListUnmanaged(Node).empty;
    var open_stack: [MAX_CAPS]u8 = undefined;
    var open_sp: usize = 0;
    var next_group: u8 = 1;

    var i: usize = 0;
    while (i < pat.len) {
        const c = pat[i];
        if (c == '^' and i == 0) {
            try nodes.append(alloc, .{ .kind = .bol });
            i += 1;
            continue;
        }
        if (c == '$' and i + 1 == pat.len) {
            try nodes.append(alloc, .{ .kind = .eol });
            i += 1;
            continue;
        }
        if (c == '\\' and i + 1 < pat.len) {
            const esc = pat[i + 1];
            if (esc == '(') {
                const g = next_group;
                if (g < MAX_CAPS) next_group += 1;
                if (open_sp < MAX_CAPS) {
                    open_stack[open_sp] = g;
                    open_sp += 1;
                }
                try nodes.append(alloc, .{ .kind = .save_open, .group = g });
                i += 2;
                continue;
            }
            if (esc == ')') {
                const g = if (open_sp > 0) blk: {
                    open_sp -= 1;
                    break :blk open_stack[open_sp];
                } else 0;
                try nodes.append(alloc, .{ .kind = .save_close, .group = g });
                i += 2;
                continue;
            }
            const lit: u8 = switch (esc) {
                'n' => '\n',
                't' => '\t',
                'r' => '\r',
                else => esc,
            };
            var node = Node{ .kind = .lit, .ch = lit };
            i += 2;
            if (i < pat.len and pat[i] == '*') {
                node.quant = .star;
                i += 1;
            }
            try nodes.append(alloc, node);
            continue;
        }
        if (c == '[') {
            i += 1;
            var neg = false;
            if (i < pat.len and pat[i] == '^') {
                neg = true;
                i += 1;
            }
            var bm: [32]u8 = @splat(0);
            var first = true;
            while (i < pat.len and (pat[i] != ']' or first)) {
                first = false;
                var c1 = pat[i];
                i += 1;
                if (c1 == '\\' and i < pat.len) {
                    const esc = pat[i];
                    i += 1;
                    c1 = switch (esc) {
                        'n' => '\n',
                        't' => '\t',
                        'r' => '\r',
                        else => esc,
                    };
                }
                if (i + 1 < pat.len and pat[i] == '-' and pat[i + 1] != ']') {
                    const c2 = pat[i + 1];
                    i += 2;
                    const lo = @min(c1, c2);
                    const hi = @max(c1, c2);
                    var ch: usize = lo;
                    while (ch <= hi) : (ch += 1) setBit(&bm, @intCast(ch));
                } else {
                    setBit(&bm, c1);
                }
            }
            if (i < pat.len and pat[i] == ']') i += 1;
            if (neg) {
                for (&bm) |*b| b.* = ~b.*;
            }
            var node = Node{ .kind = .class, .bitmap = bm };
            if (i < pat.len and pat[i] == '*') {
                node.quant = .star;
                i += 1;
            }
            try nodes.append(alloc, node);
            continue;
        }
        var node = if (c == '.') Node{ .kind = .any } else Node{ .kind = .lit, .ch = c };
        i += 1;
        if (i < pat.len and pat[i] == '*') {
            node.quant = .star;
            i += 1;
        }
        try nodes.append(alloc, node);
    }

    return .{
        .nodes = try nodes.toOwnedSlice(alloc),
        .num_groups = next_group,
    };
}

fn matchAtom(node: *const Node, ch: u8) bool {
    return switch (node.kind) {
        .lit => ch == node.ch,
        .any => ch != '\n',
        .class => hasBit(&node.bitmap, ch),
        else => false,
    };
}

fn matchHere(nodes: []const Node, ni: usize, text: []const u8, ti: usize, caps_s: *[MAX_CAPS]i32, caps_e: *[MAX_CAPS]i32) ?usize {
    if (ni == nodes.len) return ti;
    const node = &nodes[ni];

    switch (node.kind) {
        .bol => {
            if (ti == 0) return matchHere(nodes, ni + 1, text, ti, caps_s, caps_e);
            return null;
        },
        .eol => {
            if (ti == text.len) return matchHere(nodes, ni + 1, text, ti, caps_s, caps_e);
            return null;
        },
        .save_open => {
            const old = caps_s[node.group];
            caps_s[node.group] = @intCast(ti);
            if (matchHere(nodes, ni + 1, text, ti, caps_s, caps_e)) |end_pos| return end_pos;
            caps_s[node.group] = old;
            return null;
        },
        .save_close => {
            const old = caps_e[node.group];
            caps_e[node.group] = @intCast(ti);
            if (matchHere(nodes, ni + 1, text, ti, caps_s, caps_e)) |end_pos| return end_pos;
            caps_e[node.group] = old;
            return null;
        },
        else => {},
    }

    if (node.quant == .star) {
        var max_ti = ti;
        while (max_ti < text.len and matchAtom(node, text[max_ti])) {
            max_ti += 1;
        }
        var cur = max_ti;
        while (true) {
            if (matchHere(nodes, ni + 1, text, cur, caps_s, caps_e)) |end_pos| return end_pos;
            if (cur == ti) break;
            cur -= 1;
        }
        return null;
    }

    if (ti < text.len and matchAtom(node, text[ti])) {
        return matchHere(nodes, ni + 1, text, ti + 1, caps_s, caps_e);
    }
    return null;
}

pub fn findFrom(re: *const Regex, text: []const u8, start_pos: usize) Match {
    var m = Match{
        .matched = false,
        .starts = @splat(-1),
        .ends = @splat(-1),
    };

    var pos = start_pos;
    while (pos <= text.len) : (pos += 1) {
        if (re.nodes.len > 0 and re.nodes[0].kind == .bol and pos > 0) break;
        m.starts = @splat(-1);
        m.ends = @splat(-1);
        if (matchHere(re.nodes, 0, text, pos, &m.starts, &m.ends)) |end_pos| {
            m.matched = true;
            m.starts[0] = @intCast(pos);
            m.ends[0] = @intCast(end_pos);
            return m;
        }
    }
    return m;
}
