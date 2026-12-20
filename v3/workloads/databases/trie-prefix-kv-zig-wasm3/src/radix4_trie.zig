const std = @import("std");

pub const INVALID_NODE: u32 = 0xFFFF_FFFF;
pub const MAX_KEY_BYTES: usize = 128;

pub const Node = struct {
    children: [4]u32,
    edge_off: u32,
    edge_len: u16, // compressed edge length in 2-bit dibits
    has_value: bool,
    value: u64,
};

pub const PrefixMatch = struct {
    key_len: usize,
    value: u64,
};

pub const Radix4Trie = struct {
    alloc: std.mem.Allocator,
    nodes: std.ArrayListUnmanaged(Node),
    edges: std.ArrayListUnmanaged(u8),
    len: usize,
    splits: u64,
    merges: u64,

    pub fn init(alloc: std.mem.Allocator) !Radix4Trie {
        var nodes: std.ArrayListUnmanaged(Node) = .empty;
        try nodes.append(alloc, .{
            .children = .{ INVALID_NODE, INVALID_NODE, INVALID_NODE, INVALID_NODE },
            .edge_off = 0,
            .edge_len = 0,
            .has_value = false,
            .value = 0,
        });
        return .{
            .alloc = alloc,
            .nodes = nodes,
            .edges = .empty,
            .len = 0,
            .splits = 0,
            .merges = 0,
        };
    }

    inline fn keyDibit(key: []const u8, dibit_idx: usize) u2 {
        const byte = key[dibit_idx >> 2];
        const shift: u3 = @intCast((3 - (dibit_idx & 3)) * 2);
        return @intCast((byte >> shift) & 3);
    }

    fn allocNode(self: *Radix4Trie, edge_dibits: []const u8, has_val: bool, val: u64) !u32 {
        const off: u32 = @intCast(self.edges.items.len);
        if (edge_dibits.len > 0) {
            try self.edges.appendSlice(self.alloc, edge_dibits);
        }
        const idx: u32 = @intCast(self.nodes.items.len);
        try self.nodes.append(self.alloc, .{
            .children = .{ INVALID_NODE, INVALID_NODE, INVALID_NODE, INVALID_NODE },
            .edge_off = off,
            .edge_len = @intCast(edge_dibits.len),
            .has_value = has_val,
            .value = val,
        });
        return idx;
    }

    fn allocKeySliceNode(self: *Radix4Trie, key: []const u8, start_dibit: usize, total_dibits: usize, val: u64) !u32 {
        const off: u32 = @intCast(self.edges.items.len);
        var d = start_dibit;
        while (d < total_dibits) : (d += 1) {
            try self.edges.append(self.alloc, keyDibit(key, d));
        }
        const idx: u32 = @intCast(self.nodes.items.len);
        try self.nodes.append(self.alloc, .{
            .children = .{ INVALID_NODE, INVALID_NODE, INVALID_NODE, INVALID_NODE },
            .edge_off = off,
            .edge_len = @intCast(total_dibits - start_dibit),
            .has_value = true,
            .value = val,
        });
        return idx;
    }

    pub fn put(self: *Radix4Trie, key: []const u8, val: u64) !bool {
        const total_dibits = key.len * 4;
        var node_idx: u32 = 0;
        var pos: usize = 0;

        while (true) {
            const node = &self.nodes.items[node_idx];
            const elen: usize = node.edge_len;
            const eoff: usize = node.edge_off;

            var matched: usize = 0;
            while (matched < elen and pos + matched < total_dibits) : (matched += 1) {
                if (self.edges.items[eoff + matched] != keyDibit(key, pos + matched)) {
                    break;
                }
            }

            if (matched < elen) {
                // Split compressed edge slice at `matched`
                self.splits += 1;
                const old_dibit = self.edges.items[eoff + matched];
                const rem_off = eoff + matched + 1;
                const rem_len = elen - (matched + 1);

                // Copy remainder edge out before mutating edges array
                var rem_buf: [MAX_KEY_BYTES * 4]u8 = undefined;
                if (rem_len > 0) {
                    @memcpy(rem_buf[0..rem_len], self.edges.items[rem_off .. rem_off + rem_len]);
                }

                // Allocate child holding the old node's suffix, children, and value
                const old_children = self.nodes.items[node_idx].children;
                const old_has_val = self.nodes.items[node_idx].has_value;
                const old_val = self.nodes.items[node_idx].value;

                const old_child_idx = try self.allocNode(rem_buf[0..rem_len], old_has_val, old_val);
                self.nodes.items[old_child_idx].children = old_children;

                // Truncate current node into an internal branch node at `matched`
                self.nodes.items[node_idx].edge_len = @intCast(matched);
                self.nodes.items[node_idx].children = .{ INVALID_NODE, INVALID_NODE, INVALID_NODE, INVALID_NODE };
                self.nodes.items[node_idx].children[old_dibit] = old_child_idx;

                pos += matched;
                if (pos == total_dibits) {
                    self.nodes.items[node_idx].has_value = true;
                    self.nodes.items[node_idx].value = val;
                    self.len += 1;
                    return true;
                } else {
                    self.nodes.items[node_idx].has_value = false;
                    self.nodes.items[node_idx].value = 0;
                    const new_dibit = keyDibit(key, pos);
                    const new_child_idx = try self.allocKeySliceNode(key, pos + 1, total_dibits, val);
                    self.nodes.items[node_idx].children[new_dibit] = new_child_idx;
                    self.len += 1;
                    return true;
                }
            }

            pos += elen;
            if (pos == total_dibits) {
                const n = &self.nodes.items[node_idx];
                const inserted = !n.has_value;
                n.has_value = true;
                n.value = val;
                if (inserted) self.len += 1;
                return inserted;
            }

            const d = keyDibit(key, pos);
            const child = self.nodes.items[node_idx].children[d];
            if (child == INVALID_NODE) {
                const new_child = try self.allocKeySliceNode(key, pos + 1, total_dibits, val);
                self.nodes.items[node_idx].children[d] = new_child;
                self.len += 1;
                return true;
            }
            pos += 1;
            node_idx = child;
        }
    }

    pub fn get(self: *const Radix4Trie, key: []const u8) ?u64 {
        const total_dibits = key.len * 4;
        var node_idx: u32 = 0;
        var pos: usize = 0;

        while (true) {
            const node = &self.nodes.items[node_idx];
            const elen: usize = node.edge_len;
            if (pos + elen > total_dibits) return null;
            const eoff: usize = node.edge_off;
            var i: usize = 0;
            while (i < elen) : (i += 1) {
                if (self.edges.items[eoff + i] != keyDibit(key, pos + i)) return null;
            }
            pos += elen;
            if (pos == total_dibits) {
                return if (node.has_value) node.value else null;
            }
            const d = keyDibit(key, pos);
            const child = node.children[d];
            if (child == INVALID_NODE) return null;
            pos += 1;
            node_idx = child;
        }
    }

    pub fn longestPrefixMatch(self: *const Radix4Trie, key: []const u8) ?PrefixMatch {
        const total_dibits = key.len * 4;
        var node_idx: u32 = 0;
        var pos: usize = 0;
        var best: ?PrefixMatch = null;

        while (true) {
            const node = &self.nodes.items[node_idx];
            const elen: usize = node.edge_len;
            if (pos + elen > total_dibits) break;
            const eoff: usize = node.edge_off;
            var i: usize = 0;
            while (i < elen) : (i += 1) {
                if (self.edges.items[eoff + i] != keyDibit(key, pos + i)) {
                    return best;
                }
            }
            pos += elen;
            if (node.has_value and (pos & 3) == 0) {
                best = .{ .key_len = pos >> 2, .value = node.value };
            }
            if (pos == total_dibits) break;
            const d = keyDibit(key, pos);
            const child = node.children[d];
            if (child == INVALID_NODE) break;
            pos += 1;
            node_idx = child;
        }
        return best;
    }

    pub fn delete(self: *Radix4Trie, key: []const u8) !bool {
        const total_dibits = key.len * 4;
        var path_nodes: [MAX_KEY_BYTES * 4 + 1]u32 = undefined;
        var path_dibits: [MAX_KEY_BYTES * 4 + 1]u2 = undefined;
        var depth: usize = 0;

        var node_idx: u32 = 0;
        var pos: usize = 0;

        while (true) {
            const node = &self.nodes.items[node_idx];
            const elen: usize = node.edge_len;
            if (pos + elen > total_dibits) return false;
            const eoff: usize = node.edge_off;
            var i: usize = 0;
            while (i < elen) : (i += 1) {
                if (self.edges.items[eoff + i] != keyDibit(key, pos + i)) return false;
            }
            pos += elen;
            if (pos == total_dibits) {
                if (!node.has_value) return false;
                self.nodes.items[node_idx].has_value = false;
                self.nodes.items[node_idx].value = 0;
                self.len -= 1;
                break;
            }
            const d = keyDibit(key, pos);
            const child = node.children[d];
            if (child == INVALID_NODE) return false;
            path_nodes[depth] = node_idx;
            path_dibits[depth] = d;
            depth += 1;
            pos += 1;
            node_idx = child;
        }

        // Bottom-up path re-compression / dead leaf pruning
        while (true) {
            const cur = self.nodes.items[node_idx];
            var child_cnt: usize = 0;
            var only_dibit: u2 = 0;
            var only_child: u32 = INVALID_NODE;
            for (cur.children, 0..) |ch, idx| {
                if (ch != INVALID_NODE) {
                    child_cnt += 1;
                    only_dibit = @intCast(idx);
                    only_child = ch;
                }
            }

            if (!cur.has_value and child_cnt == 0 and depth > 0) {
                depth -= 1;
                const parent_idx = path_nodes[depth];
                self.nodes.items[parent_idx].children[path_dibits[depth]] = INVALID_NODE;
                node_idx = parent_idx;
                continue;
            }

            if (!cur.has_value and child_cnt == 1 and node_idx != 0) {
                // Merge node_idx with its single child into a combined compressed edge slice
                self.merges += 1;
                const ch = self.nodes.items[only_child];
                const new_off: u32 = @intCast(self.edges.items.len);
                const cur_off: usize = cur.edge_off;
                const cur_len: usize = cur.edge_len;
                const ch_off: usize = ch.edge_off;
                const ch_len: usize = ch.edge_len;

                try self.edges.ensureUnusedCapacity(self.alloc, cur_len + 1 + ch_len);
                if (cur_len > 0) {
                    self.edges.appendSliceAssumeCapacity(self.edges.items[cur_off .. cur_off + cur_len]);
                }
                self.edges.appendAssumeCapacity(@intCast(only_dibit));
                if (ch_len > 0) {
                    self.edges.appendSliceAssumeCapacity(self.edges.items[ch_off .. ch_off + ch_len]);
                }

                self.nodes.items[node_idx].edge_off = new_off;
                self.nodes.items[node_idx].edge_len = @intCast(cur_len + 1 + ch_len);
                self.nodes.items[node_idx].children = ch.children;
                self.nodes.items[node_idx].has_value = ch.has_value;
                self.nodes.items[node_idx].value = ch.value;
            }
            break;
        }
        return true;
    }

    pub const CursorEntry = struct {
        key: []const u8,
        value: u64,
    };

    const Frame = struct {
        node_idx: u32,
        next_child: u8, // 0..3 for children, 4 = done
        saved_dibits: u16,
        emitted_self: bool,
    };

    pub const PrefixCursor = struct {
        trie: *const Radix4Trie,
        stack: [MAX_KEY_BYTES * 4 + 2]Frame,
        sp: usize,
        dibit_path: [MAX_KEY_BYTES * 4]u8,
        dibit_len: usize,
        key_buf: [MAX_KEY_BYTES]u8,

        pub fn init(trie: *const Radix4Trie, prefix: []const u8) PrefixCursor {
            var cur = PrefixCursor{
                .trie = trie,
                .stack = undefined,
                .sp = 0,
                .dibit_path = undefined,
                .dibit_len = 0,
                .key_buf = undefined,
            };

            const total_dibits = prefix.len * 4;
            var node_idx: u32 = 0;
            var pos: usize = 0;

            while (true) {
                const node = &trie.nodes.items[node_idx];
                const elen: usize = node.edge_len;
                const eoff: usize = node.edge_off;

                var i: usize = 0;
                while (i < elen and pos + i < total_dibits) : (i += 1) {
                    if (trie.edges.items[eoff + i] != keyDibit(prefix, pos + i)) {
                        return cur; // empty cursor
                    }
                }

                // Append entire edge slice of `node` to `dibit_path`
                var j: usize = 0;
                while (j < elen) : (j += 1) {
                    cur.dibit_path[cur.dibit_len] = trie.edges.items[eoff + j];
                    cur.dibit_len += 1;
                }
                pos += elen;

                if (pos >= total_dibits) {
                    cur.stack[0] = .{
                        .node_idx = node_idx,
                        .next_child = 0,
                        .saved_dibits = @intCast(cur.dibit_len),
                        .emitted_self = false,
                    };
                    cur.sp = 1;
                    return cur;
                }

                const d = keyDibit(prefix, pos);
                const child = node.children[d];
                if (child == INVALID_NODE) return cur;
                cur.dibit_path[cur.dibit_len] = d;
                cur.dibit_len += 1;
                pos += 1;
                node_idx = child;
            }
        }

        pub fn next(self: *PrefixCursor) ?CursorEntry {
            while (self.sp > 0) {
                const top = &self.stack[self.sp - 1];
                const node = &self.trie.nodes.items[top.node_idx];

                if (!top.emitted_self) {
                    top.emitted_self = true;
                    if (node.has_value and (self.dibit_len & 3) == 0) {
                        const klen = self.dibit_len >> 2;
                        var b: usize = 0;
                        while (b < klen) : (b += 1) {
                            const o = b * 4;
                            self.key_buf[b] = (@as(u8, self.dibit_path[o]) << 6) |
                                (@as(u8, self.dibit_path[o + 1]) << 4) |
                                (@as(u8, self.dibit_path[o + 2]) << 2) |
                                @as(u8, self.dibit_path[o + 3]);
                        }
                        return .{
                            .key = self.key_buf[0..klen],
                            .value = node.value,
                        };
                    }
                }

                var pushed = false;
                while (top.next_child < 4) {
                    const d = top.next_child;
                    top.next_child += 1;
                    const ch = node.children[d];
                    if (ch != INVALID_NODE) {
                        const ch_node = &self.trie.nodes.items[ch];
                        self.dibit_path[self.dibit_len] = d;
                        self.dibit_len += 1;
                        const eoff: usize = ch_node.edge_off;
                        const elen: usize = ch_node.edge_len;
                        var i: usize = 0;
                        while (i < elen) : (i += 1) {
                            self.dibit_path[self.dibit_len] = self.trie.edges.items[eoff + i];
                            self.dibit_len += 1;
                        }
                        self.stack[self.sp] = .{
                            .node_idx = ch,
                            .next_child = 0,
                            .saved_dibits = @intCast(self.dibit_len),
                            .emitted_self = false,
                        };
                        self.sp += 1;
                        pushed = true;
                        break;
                    }
                }

                if (!pushed) {
                    self.sp -= 1;
                    if (self.sp > 0) {
                        self.dibit_len = self.stack[self.sp - 1].saved_dibits;
                    }
                }
            }
            return null;
        }
    };
};
