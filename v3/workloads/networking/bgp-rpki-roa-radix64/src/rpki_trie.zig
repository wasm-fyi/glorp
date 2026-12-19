const std = @import("std");
const pfx = @import("prefix.zig");

pub const NO_NODE: u32 = 0xFFFF_FFFF;

pub const VrpEntry = struct {
    origin_asn: u32,
    max_len: u8,
    active: u8,
    _pad: u16 = 0,
    next: u32,
};

pub const RovOutcome = struct {
    state: pfx.RovState,
    covering_vrps: u16,
    matched_max_len: u8,
};

/// Generic path-compressed 64-bit binary radix trie for RPKI Validated ROA Payloads (VRPs).
/// Implements exact RFC 6811 Section 2 Route Origin Validation + RFC 6483 AS0 semantics
/// and RFC 8210 RTR incremental VRP insertion/withdrawal.
pub fn VrpRadixTrie(comptime PrefixT: type) type {
    return struct {
        const Self = @This();

        pub const Node = struct {
            prefix: PrefixT,
            left: u32 = NO_NODE,
            right: u32 = NO_NODE,
            vrp_head: u32 = NO_NODE,
            active_vrps: u16 = 0,
        };

        nodes: []Node,
        node_count: usize,
        vrps: []VrpEntry,
        vrp_count: usize,
        root: u32,
        total_active_vrps: u32,

        pub fn init(alloc: std.mem.Allocator, max_nodes: usize, max_vrps: usize) !Self {
            const nodes = try alloc.alloc(Node, max_nodes);
            const vrps = try alloc.alloc(VrpEntry, max_vrps);
            return .{
                .nodes = nodes,
                .node_count = 0,
                .vrps = vrps,
                .vrp_count = 0,
                .root = NO_NODE,
                .total_active_vrps = 0,
            };
        }

        fn allocNode(self: *Self, prefix: PrefixT) u32 {
            if (self.node_count >= self.nodes.len) return NO_NODE;
            const idx: u32 = @intCast(self.node_count);
            self.node_count += 1;
            self.nodes[idx] = .{ .prefix = prefix };
            return idx;
        }

        fn addVrpToNode(self: *Self, node_idx: u32, origin_asn: u32, max_len: u8) bool {
            var cur = self.nodes[node_idx].vrp_head;
            while (cur != NO_NODE) {
                const entry = &self.vrps[cur];
                if (entry.origin_asn == origin_asn and entry.max_len == max_len) {
                    if (entry.active == 0) {
                        entry.active = 1;
                        self.nodes[node_idx].active_vrps += 1;
                        self.total_active_vrps += 1;
                        return true;
                    }
                    return false;
                }
                cur = entry.next;
            }
            if (self.vrp_count >= self.vrps.len) return false;
            const v_idx: u32 = @intCast(self.vrp_count);
            self.vrp_count += 1;
            self.vrps[v_idx] = .{
                .origin_asn = origin_asn,
                .max_len = max_len,
                .active = 1,
                .next = self.nodes[node_idx].vrp_head,
            };
            self.nodes[node_idx].vrp_head = v_idx;
            self.nodes[node_idx].active_vrps += 1;
            self.total_active_vrps += 1;
            return true;
        }

        /// Insert a VRP into the path-compressed Patricia radix trie.
        pub fn insertVrp(self: *Self, prefix: PrefixT, origin_asn: u32, max_len: u8) bool {
            if (self.root == NO_NODE) {
                const r = self.allocNode(prefix);
                if (r == NO_NODE) return false;
                self.root = r;
                return self.addVrpToNode(r, origin_asn, max_len);
            }

            var cur_ptr: *u32 = &self.root;
            while (true) {
                const idx = cur_ptr.*;
                if (idx == NO_NODE) {
                    const n = self.allocNode(prefix);
                    if (n == NO_NODE) return false;
                    cur_ptr.* = n;
                    return self.addVrpToNode(n, origin_asn, max_len);
                }

                const node_pfx = self.nodes[idx].prefix;
                const common = PrefixT.lcp(node_pfx, prefix);

                // Exact prefix match
                if (common == node_pfx.len and common == prefix.len) {
                    return self.addVrpToNode(idx, origin_asn, max_len);
                }

                // New prefix is more specific than current node -> descend
                if (common == node_pfx.len) {
                    const bit = prefix.getBit(common);
                    cur_ptr = if (bit == 0) &self.nodes[idx].left else &self.nodes[idx].right;
                    continue;
                }

                // Current node is more specific than new prefix -> insert new prefix above
                if (common == prefix.len) {
                    const new_idx = self.allocNode(prefix);
                    if (new_idx == NO_NODE) return false;
                    const bit = node_pfx.getBit(common);
                    if (bit == 0) {
                        self.nodes[new_idx].left = idx;
                    } else {
                        self.nodes[new_idx].right = idx;
                    }
                    cur_ptr.* = new_idx;
                    return self.addVrpToNode(new_idx, origin_asn, max_len);
                }

                // Divergence at bit `common` -> create glue internal node at LCP(node_pfx, prefix)
                const glue_pfx = if (PrefixT == pfx.Prefix4)
                    pfx.Prefix4.make(prefix.addr, common)
                else
                    pfx.Prefix6.make(prefix.bytes, common);

                const glue_idx = self.allocNode(glue_pfx);
                const leaf_idx = self.allocNode(prefix);
                if (glue_idx == NO_NODE or leaf_idx == NO_NODE) return false;

                const new_bit = prefix.getBit(common);
                if (new_bit == 0) {
                    self.nodes[glue_idx].left = leaf_idx;
                    self.nodes[glue_idx].right = idx;
                } else {
                    self.nodes[glue_idx].left = idx;
                    self.nodes[glue_idx].right = leaf_idx;
                }
                cur_ptr.* = glue_idx;
                return self.addVrpToNode(leaf_idx, origin_asn, max_len);
            }
        }

        /// Withdraw a VRP (RFC 8210 RTR withdrawal PDU).
        pub fn withdrawVrp(self: *Self, prefix: PrefixT, origin_asn: u32, max_len: u8) bool {
            var idx = self.root;
            while (idx != NO_NODE) {
                const node = &self.nodes[idx];
                const common = PrefixT.lcp(node.prefix, prefix);
                if (common < node.prefix.len) return false;
                if (node.prefix.len == prefix.len) {
                    var cur = node.vrp_head;
                    while (cur != NO_NODE) {
                        const entry = &self.vrps[cur];
                        if (entry.active != 0 and entry.origin_asn == origin_asn and entry.max_len == max_len) {
                            entry.active = 0;
                            node.active_vrps -= 1;
                            self.total_active_vrps -= 1;
                            return true;
                        }
                        cur = entry.next;
                    }
                    return false;
                }
                const bit = prefix.getBit(node.prefix.len);
                idx = if (bit == 0) node.left else node.right;
            }
            return false;
        }

        /// RFC 6811 Section 2 Route Origin Validation against all covering VRPs.
        pub fn validate(self: *const Self, route_pfx: PrefixT, origin_asn: u32) RovOutcome {
            var idx = self.root;
            var covering_vrps: u16 = 0;
            var matched_valid = false;
            var matched_max_len: u8 = 0;
            var saw_asn_match_len_fail = false;
            var saw_as0 = false;

            while (idx != NO_NODE) {
                const node = &self.nodes[idx];
                // Stop if this node cannot possibly cover route_pfx
                if (node.prefix.len > route_pfx.len) break;
                if (!node.prefix.covers(route_pfx)) break;

                // Inspect all active VRPs attached at this covering prefix
                if (node.active_vrps > 0) {
                    var v_idx = node.vrp_head;
                    while (v_idx != NO_NODE) {
                        const vrp = &self.vrps[v_idx];
                        if (vrp.active != 0) {
                            covering_vrps += 1;
                            if (vrp.origin_asn == 0) {
                                saw_as0 = true;
                            } else if (vrp.origin_asn == origin_asn) {
                                if (route_pfx.len <= vrp.max_len) {
                                    matched_valid = true;
                                    if (vrp.max_len > matched_max_len) {
                                        matched_max_len = vrp.max_len;
                                    }
                                } else {
                                    saw_asn_match_len_fail = true;
                                }
                            }
                        }
                        v_idx = vrp.next;
                    }
                }

                if (node.prefix.len == route_pfx.len) break;
                const bit = route_pfx.getBit(node.prefix.len);
                idx = if (bit == 0) node.left else node.right;
            }

            if (matched_valid) {
                return .{ .state = .valid, .covering_vrps = covering_vrps, .matched_max_len = matched_max_len };
            }
            if (covering_vrps == 0) {
                return .{ .state = .not_found, .covering_vrps = 0, .matched_max_len = 0 };
            }
            if (saw_asn_match_len_fail) {
                return .{ .state = .invalid_length, .covering_vrps = covering_vrps, .matched_max_len = 0 };
            }
            if (saw_as0) {
                return .{ .state = .invalid_as0, .covering_vrps = covering_vrps, .matched_max_len = 0 };
            }
            return .{ .state = .invalid_asn, .covering_vrps = covering_vrps, .matched_max_len = 0 };
        }
    };
}
