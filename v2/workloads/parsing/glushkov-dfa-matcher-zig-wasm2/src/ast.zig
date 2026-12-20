pub const CharSet = struct {
    lo: u64 = 0, // chars 0..63
    hi: u64 = 0, // chars 64..127

    pub fn empty() CharSet {
        return .{ .lo = 0, .hi = 0 };
    }

    pub fn add(self: *CharSet, ch: u8) void {
        if (ch < 64) {
            self.lo |= (@as(u64, 1) << @intCast(ch));
        } else if (ch < 128) {
            self.hi |= (@as(u64, 1) << @intCast(ch - 64));
        }
    }

    pub fn addRange(self: *CharSet, from: u8, to: u8) void {
        var c: u16 = from;
        while (c <= to and c < 128) : (c += 1) {
            self.add(@intCast(c));
        }
    }

    pub fn contains(self: CharSet, ch: u8) bool {
        if (ch < 64) {
            return (self.lo & (@as(u64, 1) << @intCast(ch))) != 0;
        } else if (ch < 128) {
            return (self.hi & (@as(u64, 1) << @intCast(ch - 64))) != 0;
        }
        return false;
    }

    pub fn invertAscii(self: *CharSet) void {
        self.lo = ~self.lo;
        self.hi = ~self.hi;
    }

    pub fn unionWith(self: *CharSet, other: CharSet) void {
        self.lo |= other.lo;
        self.hi |= other.hi;
    }
};

pub const NodeKind = enum(u8) {
    empty_eps,
    literal,
    concat,
    alt,
    star,
    plus,
    opt,
};

pub const MAX_AST_NODES = 512;

pub const AstNode = struct {
    kind: NodeKind = .empty_eps,
    charset: CharSet = .{},
    left: u16 = 0,
    right: u16 = 0,
    pos_id: u16 = 0,
};

pub const Parser = struct {
    src: []const u8,
    idx: usize = 0,
    nodes: [MAX_AST_NODES]AstNode = @splat(.{}),
    node_count: u16 = 0,
    ok: bool = true,

    pub fn init(src: []const u8) Parser {
        return .{ .src = src };
    }

    fn allocNode(self: *Parser, node: AstNode) u16 {
        if (self.node_count >= MAX_AST_NODES) {
            self.ok = false;
            return 0;
        }
        const id = self.node_count;
        self.nodes[id] = node;
        self.node_count += 1;
        return id;
    }

    fn cloneSubtree(self: *Parser, id: u16) u16 {
        if (!self.ok) return 0;
        const n = self.nodes[id];
        switch (n.kind) {
            .empty_eps, .literal => return self.allocNode(n),
            .star, .plus, .opt => {
                const c = self.cloneSubtree(n.left);
                return self.allocNode(.{ .kind = n.kind, .left = c });
            },
            .concat, .alt => {
                const l = self.cloneSubtree(n.left);
                const r = self.cloneSubtree(n.right);
                return self.allocNode(.{ .kind = n.kind, .left = l, .right = r });
            },
        }
    }

    pub fn parse(self: *Parser) ?u16 {
        const root = self.parseAlt();
        if (!self.ok or self.idx != self.src.len) return null;
        return root;
    }

    fn parseAlt(self: *Parser) u16 {
        var left = self.parseConcat();
        while (self.ok and self.idx < self.src.len and self.src[self.idx] == '|') {
            self.idx += 1;
            const right = self.parseConcat();
            left = self.allocNode(.{ .kind = .alt, .left = left, .right = right });
        }
        return left;
    }

    fn parseConcat(self: *Parser) u16 {
        var has_node = false;
        var acc: u16 = 0;
        while (self.ok and self.idx < self.src.len) {
            const c = self.src[self.idx];
            if (c == '|' or c == ')') break;
            const term = self.parseRepeat();
            if (!has_node) {
                acc = term;
                has_node = true;
            } else {
                acc = self.allocNode(.{ .kind = .concat, .left = acc, .right = term });
            }
        }
        if (!has_node) {
            return self.allocNode(.{ .kind = .empty_eps });
        }
        return acc;
    }

    fn parseUint(self: *Parser) ?u16 {
        const start = self.idx;
        var val: u16 = 0;
        while (self.idx < self.src.len and self.src[self.idx] >= '0' and self.src[self.idx] <= '9') {
            const d: u16 = self.src[self.idx] - '0';
            if (val > 64) return null;
            val = val * 10 + d;
            self.idx += 1;
        }
        if (self.idx == start) return null;
        return val;
    }

    fn parseRepeat(self: *Parser) u16 {
        var atom = self.parseAtom();
        while (self.ok and self.idx < self.src.len) {
            const c = self.src[self.idx];
            if (c == '*') {
                self.idx += 1;
                atom = self.allocNode(.{ .kind = .star, .left = atom });
            } else if (c == '+') {
                self.idx += 1;
                atom = self.allocNode(.{ .kind = .plus, .left = atom });
            } else if (c == '?') {
                self.idx += 1;
                atom = self.allocNode(.{ .kind = .opt, .left = atom });
            } else if (c == '{') {
                self.idx += 1;
                const min_rep = self.parseUint() orelse {
                    self.ok = false;
                    return 0;
                };
                var max_rep: ?u16 = min_rep;
                if (self.idx < self.src.len and self.src[self.idx] == ',') {
                    self.idx += 1;
                    if (self.idx < self.src.len and self.src[self.idx] == '}') {
                        max_rep = null;
                    } else {
                        max_rep = self.parseUint() orelse {
                            self.ok = false;
                            return 0;
                        };
                    }
                }
                if (self.idx >= self.src.len or self.src[self.idx] != '}') {
                    self.ok = false;
                    return 0;
                }
                self.idx += 1;
                if (max_rep) |mx| {
                    if (mx < min_rep or mx > 16) {
                        self.ok = false;
                        return 0;
                    }
                }
                atom = self.expandBounded(atom, min_rep, max_rep);
            } else {
                break;
            }
        }
        return atom;
    }

    fn expandBounded(self: *Parser, base: u16, min_rep: u16, max_rep: ?u16) u16 {
        var acc: ?u16 = null;
        var i: u16 = 0;
        while (i < min_rep) : (i += 1) {
            const copy = if (i == 0) base else self.cloneSubtree(base);
            acc = if (acc) |a| self.allocNode(.{ .kind = .concat, .left = a, .right = copy }) else copy;
        }
        if (max_rep) |mx| {
            while (i < mx) : (i += 1) {
                const copy = if (i == 0 and min_rep == 0) base else self.cloneSubtree(base);
                const opt_node = self.allocNode(.{ .kind = .opt, .left = copy });
                acc = if (acc) |a| self.allocNode(.{ .kind = .concat, .left = a, .right = opt_node }) else opt_node;
            }
        } else {
            const copy = if (min_rep == 0) base else self.cloneSubtree(base);
            const star_node = self.allocNode(.{ .kind = .star, .left = copy });
            acc = if (acc) |a| self.allocNode(.{ .kind = .concat, .left = a, .right = star_node }) else star_node;
        }
        return acc orelse self.allocNode(.{ .kind = .empty_eps });
    }

    fn escapeSet(esc: u8) CharSet {
        var cs = CharSet.empty();
        switch (esc) {
            'd' => cs.addRange('0', '9'),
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
            'n' => cs.add('\n'),
            't' => cs.add('\t'),
            'r' => cs.add('\r'),
            else => cs.add(esc),
        }
        return cs;
    }

    fn parseClass(self: *Parser) CharSet {
        var cs = CharSet.empty();
        var negate = false;
        if (self.idx < self.src.len and self.src[self.idx] == '^') {
            negate = true;
            self.idx += 1;
        }
        var first = true;
        while (self.idx < self.src.len) {
            const c = self.src[self.idx];
            if (c == ']' and !first) {
                self.idx += 1;
                if (negate) cs.invertAscii();
                return cs;
            }
            first = false;
            var ch: u8 = c;
            if (c == '\\' and self.idx + 1 < self.src.len) {
                self.idx += 1;
                const esc = self.src[self.idx];
                if (esc == 'd' or esc == 'w' or esc == 's') {
                    cs.unionWith(escapeSet(esc));
                    self.idx += 1;
                    continue;
                }
                ch = esc;
            }
            self.idx += 1;
            if (self.idx + 1 < self.src.len and self.src[self.idx] == '-' and self.src[self.idx + 1] != ']') {
                self.idx += 1; // '-'
                var hi = self.src[self.idx];
                if (hi == '\\' and self.idx + 1 < self.src.len) {
                    self.idx += 1;
                    hi = self.src[self.idx];
                }
                self.idx += 1;
                if (ch <= hi) cs.addRange(ch, hi);
            } else {
                cs.add(ch);
            }
        }
        self.ok = false;
        return cs;
    }

    fn parseAtom(self: *Parser) u16 {
        if (self.idx >= self.src.len) {
            self.ok = false;
            return 0;
        }
        const c = self.src[self.idx];
        if (c == '(') {
            self.idx += 1;
            const inner = self.parseAlt();
            if (self.idx >= self.src.len or self.src[self.idx] != ')') {
                self.ok = false;
                return 0;
            }
            self.idx += 1;
            return inner;
        }
        if (c == '[') {
            self.idx += 1;
            const cs = self.parseClass();
            return self.allocNode(.{ .kind = .literal, .charset = cs });
        }
        if (c == '.') {
            self.idx += 1;
            var cs = CharSet.empty();
            cs.addRange(0, 127);
            // Exclude '\n'
            cs.lo &= ~(@as(u64, 1) << '\n');
            return self.allocNode(.{ .kind = .literal, .charset = cs });
        }
        if (c == '\\') {
            self.idx += 1;
            if (self.idx >= self.src.len) {
                self.ok = false;
                return 0;
            }
            const esc = self.src[self.idx];
            self.idx += 1;
            return self.allocNode(.{ .kind = .literal, .charset = escapeSet(esc) });
        }
        if (c == '*' or c == '+' or c == '?' or c == '{') {
            self.ok = false;
            return 0;
        }
        self.idx += 1;
        var cs = CharSet.empty();
        cs.add(c);
        return self.allocNode(.{ .kind = .literal, .charset = cs });
    }
};
