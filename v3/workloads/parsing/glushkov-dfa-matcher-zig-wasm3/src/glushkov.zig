const ast = @import("ast.zig");

pub const MAX_POS = 128;

pub const PosSet = struct {
    lo: u64 = 0,
    hi: u64 = 0,

    pub fn empty() PosSet {
        return .{ .lo = 0, .hi = 0 };
    }

    pub fn singleton(p: u16) PosSet {
        var s = PosSet.empty();
        s.insert(p);
        return s;
    }

    pub fn insert(self: *PosSet, p: u16) void {
        if (p < 64) {
            self.lo |= (@as(u64, 1) << @intCast(p));
        } else if (p < 128) {
            self.hi |= (@as(u64, 1) << @intCast(p - 64));
        }
    }

    pub fn contains(self: PosSet, p: u16) bool {
        if (p < 64) {
            return (self.lo & (@as(u64, 1) << @intCast(p))) != 0;
        } else if (p < 128) {
            return (self.hi & (@as(u64, 1) << @intCast(p - 64))) != 0;
        }
        return false;
    }

    pub fn unionOf(a: PosSet, b: PosSet) PosSet {
        return .{ .lo = a.lo | b.lo, .hi = a.hi | b.hi };
    }

    pub fn unionWith(self: *PosSet, b: PosSet) void {
        self.lo |= b.lo;
        self.hi |= b.hi;
    }

    pub fn intersects(a: PosSet, b: PosSet) bool {
        return ((a.lo & b.lo) != 0) or ((a.hi & b.hi) != 0);
    }

    pub fn eql(a: PosSet, b: PosSet) bool {
        return a.lo == b.lo and a.hi == b.hi;
    }

    pub fn isEmpty(self: PosSet) bool {
        return self.lo == 0 and self.hi == 0;
    }

    pub fn hash(self: PosSet) u64 {
        var h: u64 = self.lo *% 0x9e3779b97f4a7c15;
        h ^= self.hi *% 0xbf58476d1ce4e5b9;
        return h ^ (h >> 30);
    }
};

pub const GlushkovNfa = struct {
    pos_charsets: [MAX_POS]ast.CharSet = @splat(.{}),
    followpos: [MAX_POS]PosSet = @splat(.{}),
    num_pos: u16 = 0,
    firstpos_root: PosSet = .{},
    lastpos_root: PosSet = .{},
    nullable_root: bool = false,
    ok: bool = true,
};

const EvalResult = struct {
    nullable: bool,
    firstpos: PosSet,
    lastpos: PosSet,
};

fn addFollow(nfa: *GlushkovNfa, sources: PosSet, targets: PosSet) void {
    var i: u16 = 0;
    while (i < nfa.num_pos) : (i += 1) {
        if (sources.contains(i)) {
            nfa.followpos[i].unionWith(targets);
        }
    }
}

fn evalNode(parser: *ast.Parser, nfa: *GlushkovNfa, node_id: u16) EvalResult {
    if (!nfa.ok) return .{ .nullable = false, .firstpos = .{}, .lastpos = .{} };
    const n = &parser.nodes[node_id];
    switch (n.kind) {
        .empty_eps => {
            return .{ .nullable = true, .firstpos = .{}, .lastpos = .{} };
        },
        .literal => {
            if (nfa.num_pos >= MAX_POS) {
                nfa.ok = false;
                return .{ .nullable = false, .firstpos = .{}, .lastpos = .{} };
            }
            const p = nfa.num_pos;
            nfa.num_pos += 1;
            n.pos_id = p;
            nfa.pos_charsets[p] = n.charset;
            const s = PosSet.singleton(p);
            return .{ .nullable = false, .firstpos = s, .lastpos = s };
        },
        .alt => {
            const l = evalNode(parser, nfa, n.left);
            const r = evalNode(parser, nfa, n.right);
            return .{
                .nullable = l.nullable or r.nullable,
                .firstpos = PosSet.unionOf(l.firstpos, r.firstpos),
                .lastpos = PosSet.unionOf(l.lastpos, r.lastpos),
            };
        },
        .concat => {
            const l = evalNode(parser, nfa, n.left);
            const r = evalNode(parser, nfa, n.right);
            addFollow(nfa, l.lastpos, r.firstpos);
            return .{
                .nullable = l.nullable and r.nullable,
                .firstpos = if (l.nullable) PosSet.unionOf(l.firstpos, r.firstpos) else l.firstpos,
                .lastpos = if (r.nullable) PosSet.unionOf(l.lastpos, r.lastpos) else r.lastpos,
            };
        },
        .star => {
            const c = evalNode(parser, nfa, n.left);
            addFollow(nfa, c.lastpos, c.firstpos);
            return .{
                .nullable = true,
                .firstpos = c.firstpos,
                .lastpos = c.lastpos,
            };
        },
        .plus => {
            const c = evalNode(parser, nfa, n.left);
            addFollow(nfa, c.lastpos, c.firstpos);
            return .{
                .nullable = c.nullable,
                .firstpos = c.firstpos,
                .lastpos = c.lastpos,
            };
        },
        .opt => {
            const c = evalNode(parser, nfa, n.left);
            return .{
                .nullable = true,
                .firstpos = c.firstpos,
                .lastpos = c.lastpos,
            };
        },
    }
}

pub fn buildGlushkov(parser: *ast.Parser, root_id: u16) GlushkovNfa {
    var nfa = GlushkovNfa{};
    const res = evalNode(parser, &nfa, root_id);
    nfa.nullable_root = res.nullable;
    nfa.firstpos_root = res.firstpos;
    nfa.lastpos_root = res.lastpos;
    return nfa;
}
