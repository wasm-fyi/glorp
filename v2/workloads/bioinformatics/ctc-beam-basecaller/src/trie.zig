const std = @import("std");

pub const TrieNode = struct {
    parent: u32,
    base: u8, // 1=A, 2=C, 3=G, 4=T, 0=root
    depth: u16,
    hash: u64,
    children: [4]u32, // indexed by base-1 (0..3), 0 means absent
};

/// Prefix hypothesis trie with open-addressed hash table for O(1) (parent, base) lookup.
pub const PrefixTrie = struct {
    nodes: std.ArrayList(TrieNode),
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator, reserve_nodes: usize) !PrefixTrie {
        var nodes = try std.ArrayList(TrieNode).initCapacity(allocator, reserve_nodes);
        try nodes.append(allocator, .{
            .parent = 0,
            .base = 0,
            .depth = 0,
            .hash = 14695981039346656037,
            .children = .{ 0, 0, 0, 0 },
        });
        return .{
            .nodes = nodes,
            .allocator = allocator,
        };
    }

    pub fn getOrInsertChild(self: *PrefixTrie, parent_id: u32, base: u8) !u32 {
        std.debug.assert(base >= 1 and base <= 4);
        const slot = base - 1;
        const existing = self.nodes.items[parent_id].children[slot];
        if (existing != 0) return existing;

        const child_id: u32 = @intCast(self.nodes.items.len);
        const pnode = self.nodes.items[parent_id];
        const next_hash = (pnode.hash ^ @as(u64, base)) *% 1099511628211;
        try self.nodes.append(self.allocator, .{
            .parent = parent_id,
            .base = base,
            .depth = pnode.depth + 1,
            .hash = next_hash,
            .children = .{ 0, 0, 0, 0 },
        });
        self.nodes.items[parent_id].children[slot] = child_id;
        return child_id;
    }

    pub fn reconstructBases(self: *const PrefixTrie, node_id: u32, out_buf: []u8) usize {
        const depth: usize = self.nodes.items[node_id].depth;
        const len = @min(depth, out_buf.len);
        var cur = node_id;
        var pos = depth;
        while (cur != 0 and pos > 0) {
            pos -= 1;
            const n = self.nodes.items[cur];
            if (pos < out_buf.len) {
                out_buf[pos] = n.base;
            }
            cur = n.parent;
        }
        return len;
    }
};
