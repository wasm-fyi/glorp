const std = @import("std");
const rpz = @import("rpz.zig");

extern "env" fn rpz_probe_edge_m64(table_ptr: u64, mask: u64, key: u64, want_tag: u32) i32;

pub const EdgeSlot = extern struct {
    key: u64,
    child_idx: u32,
    tag32: u32,
};

pub const TrieNode = extern struct {
    label_off: u32,
    label_len: u8,
    action: u8,
    wildcard_action: u8,
    flags: u8,
    cname_id: u32,
    rule_id: u32,
};

pub const ReversedDomainTrie = struct {
    edges: []EdgeSlot,
    nodes: []TrieNode,
    labels: []u8,
    edge_mask: usize,
    node_cap: usize,
    node_count: u32,
    label_top: u32,
    rule_count: u32,

    pub fn init(alloc: std.mem.Allocator, edge_cap: usize, max_nodes: usize, label_cap: usize) !ReversedDomainTrie {
        const edges = try alloc.alloc(EdgeSlot, edge_cap);
        @memset(std.mem.sliceAsBytes(edges), 0);

        const nodes = try alloc.alloc(TrieNode, max_nodes);
        const labels = try alloc.alloc(u8, label_cap);

        // Node 0 is root "."
        nodes[0] = .{
            .label_off = 0,
            .label_len = 0,
            .action = 0,
            .wildcard_action = 0,
            .flags = 0,
            .cname_id = 0,
            .rule_id = 0,
        };

        return .{
            .edges = edges,
            .nodes = nodes,
            .labels = labels,
            .edge_mask = edge_cap - 1,
            .node_cap = max_nodes,
            .node_count = 1,
            .label_top = 0,
            .rule_count = 0,
        };
    }

    inline fn makeEdgeKey(parent_idx: u32, h32: u32) u64 {
        return (@as(u64, 1) << 63) | (@as(u64, parent_idx) << 32) | @as(u64, h32);
    }

    fn insertEdge(self: *ReversedDomainTrie, parent_idx: u32, label: []const u8, h32: u32, tag32: u32) u32 {
        const mask: usize = self.edge_mask;
        const key = makeEdgeKey(parent_idx, h32);
        var idx: usize = @truncate((key ^ (key >> 29)) & mask);

        while (true) {
            const slot = &self.edges[idx];
            if (slot.key == 0) {
                const new_idx = self.node_count;
                if (new_idx >= self.node_cap) return parent_idx;
                self.node_count = new_idx + 1;

                const off = self.label_top;
                const llen: usize = @min(label.len, 63);
                if (@as(usize, off) + llen <= self.labels.len) {
                    for (0..llen) |k| {
                        const c = label[k];
                        self.labels[@as(usize, off) + k] = if (c >= 'A' and c <= 'Z') c + 32 else c;
                    }
                    self.label_top = off + @as(u32, @intCast(llen));
                }

                self.nodes[new_idx] = .{
                    .label_off = off,
                    .label_len = @intCast(llen),
                    .action = 0,
                    .wildcard_action = 0,
                    .flags = 0,
                    .cname_id = 0,
                    .rule_id = 0,
                };

                slot.* = .{
                    .key = key,
                    .child_idx = new_idx,
                    .tag32 = tag32,
                };
                return new_idx;
            }
            if (slot.key == key and slot.tag32 == tag32) {
                const nd = &self.nodes[slot.child_idx];
                const stored = self.labels[nd.label_off .. @as(usize, nd.label_off) + nd.label_len];
                if (rpz.labelEqlLower(stored, label)) {
                    return slot.child_idx;
                }
            }
            idx = (idx + 1) & mask;
        }
    }

    /// Inserts a reversed-label domain rule (labels given in forward order, walked right-to-left).
    pub fn insertRule(
        self: *ReversedDomainTrie,
        labels_fwd: []const []const u8,
        is_wildcard: bool,
        action: rpz.Action,
        rule_id: u32,
        cname_id: u32,
    ) void {
        var cur: u32 = 0;
        var i: usize = labels_fwd.len;
        while (i > 0) {
            i -= 1;
            const lbl = labels_fwd[i];
            const hs = rpz.hashLabel(lbl);
            cur = self.insertEdge(cur, lbl, hs.h32, hs.tag32);
        }
        if (is_wildcard) {
            self.nodes[cur].wildcard_action = @intFromEnum(action);
        } else {
            self.nodes[cur].action = @intFromEnum(action);
        }
        self.nodes[cur].rule_id = rule_id;
        self.nodes[cur].cname_id = cname_id;
        self.rule_count += 1;
    }

    /// Matches a domain (labels in forward order) using the Memory64 branch-hinted probe.
    /// Supports exact match, RPZ wildcard `*.ancestor` match, and longest-suffix policy match.
    pub fn matchDomain(
        self: *const ReversedDomainTrie,
        labels_fwd: []const []const u8,
        trigger: rpz.Trigger,
    ) rpz.Decision {
        const table_ptr: u64 = @intFromPtr(self.edges.ptr);
        const mask: u64 = @intCast(self.edge_mask);
        var cur: u32 = 0;
        var best = rpz.Decision{
            .trigger = trigger,
            .action = .none,
            .rule_id = 0,
            .cname_id = 0,
        };

        var i: usize = labels_fwd.len;
        while (i > 0) {
            i -= 1;
            const lbl = labels_fwd[i];
            const hs = rpz.hashLabel(lbl);
            const key = makeEdgeKey(cur, hs.h32);

            const child_signed = rpz_probe_edge_m64(table_ptr, mask, key, hs.tag32);
            if (child_signed < 0) {
                break;
            }
            const child: u32 = @intCast(child_signed);
            const nd = &self.nodes[child];
            const stored = self.labels[nd.label_off .. @as(usize, nd.label_off) + nd.label_len];
            if (!rpz.labelEqlLower(stored, lbl)) {
                break;
            }
            cur = child;

            if (i == 0) {
                if (nd.action != 0) {
                    best = .{
                        .trigger = trigger,
                        .action = @enumFromInt(nd.action),
                        .rule_id = nd.rule_id,
                        .cname_id = nd.cname_id,
                    };
                }
            } else {
                // Wildcard `*.parent` applies to any proper descendant
                if (nd.wildcard_action != 0) {
                    best = .{
                        .trigger = trigger,
                        .action = @enumFromInt(nd.wildcard_action),
                        .rule_id = nd.rule_id,
                        .cname_id = nd.cname_id,
                    };
                }
            }
        }
        return best;
    }
};
