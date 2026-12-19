const std = @import("std");
const pfx = @import("prefix.zig");
const rpki = @import("rpki_trie.zig");

pub const NO_NODE: u32 = 0xFFFF_FFFF;
pub const MAX_PEERS: usize = 4;

pub const PeerRoute = struct {
    present: bool = false,
    rov_state: pfx.RovState = .not_found,
    attr: pfx.BgpPathAttr = undefined,
};

pub const RibStats = struct {
    updates_processed: u32 = 0,
    withdrawals_processed: u32 = 0,
    rov_valid: u32 = 0,
    rov_not_found: u32 = 0,
    rov_invalid_asn: u32 = 0,
    rov_invalid_length: u32 = 0,
    rov_invalid_as0: u32 = 0,
    best_path_changes: u32 = 0,
    revalidated_routes: u32 = 0,
    rtr_state_transitions: u32 = 0,
    active_loc_rib_prefixes: u32 = 0,
};

/// Compare two eligible (non-invalid) BGP routes according to RFC 4271 + RFC 6811 policy.
/// Returns true if candidate `a` is strictly preferred over current best `b`.
fn isPreferred(a: *const PeerRoute, b: *const PeerRoute) bool {
    // 1. Prefer RPKI Valid over NotFound
    const a_valid: u8 = if (a.rov_state == .valid) 1 else 0;
    const b_valid: u8 = if (b.rov_state == .valid) 1 else 0;
    if (a_valid != b_valid) return a_valid > b_valid;

    // 2. Higher Local-Preference
    if (a.attr.local_pref != b.attr.local_pref) return a.attr.local_pref > b.attr.local_pref;

    // 3. Shorter AS-Path
    if (a.attr.as_path_len != b.attr.as_path_len) return a.attr.as_path_len < b.attr.as_path_len;

    // 4. Lower Origin code (IGP < EGP < Incomplete)
    const ao = @intFromEnum(a.attr.origin);
    const bo = @intFromEnum(b.attr.origin);
    if (ao != bo) return ao < bo;

    // 5. Lower Multi-Exit Discriminator (MED)
    if (a.attr.med != b.attr.med) return a.attr.med < b.attr.med;

    // 6. Lower BGP Router-ID tiebreaker
    return a.attr.router_id < b.attr.router_id;
}

/// Memory64 BGP Adj-RIB-In & Loc-RIB Radix Trie Engine.
pub fn BgpRibTrie(comptime PrefixT: type) type {
    const VrpTrieT = rpki.VrpRadixTrie(PrefixT);

    return struct {
        const Self = @This();

        pub const RibNode = struct {
            prefix: PrefixT,
            left: u32 = NO_NODE,
            right: u32 = NO_NODE,
            has_routes: bool = false,
            best_peer: i8 = -1,
            peers: [MAX_PEERS]PeerRoute = @splat(PeerRoute{}),
        };

        nodes: []RibNode,
        node_count: usize,
        root: u32,
        stats: RibStats,

        pub fn init(alloc: std.mem.Allocator, max_nodes: usize) !Self {
            const nodes = try alloc.alloc(RibNode, max_nodes);
            return .{
                .nodes = nodes,
                .node_count = 0,
                .root = NO_NODE,
                .stats = .{},
            };
        }

        fn allocNode(self: *Self, prefix: PrefixT) u32 {
            if (self.node_count >= self.nodes.len) return NO_NODE;
            const idx: u32 = @intCast(self.node_count);
            self.node_count += 1;
            self.nodes[idx] = .{ .prefix = prefix };
            return idx;
        }

        fn findOrInsertNode(self: *Self, prefix: PrefixT) u32 {
            if (self.root == NO_NODE) {
                const r = self.allocNode(prefix);
                self.root = r;
                return r;
            }
            var cur_ptr: *u32 = &self.root;
            while (true) {
                const idx = cur_ptr.*;
                if (idx == NO_NODE) {
                    const n = self.allocNode(prefix);
                    cur_ptr.* = n;
                    return n;
                }
                const node_pfx = self.nodes[idx].prefix;
                const common = PrefixT.lcp(node_pfx, prefix);

                if (common == node_pfx.len and common == prefix.len) {
                    return idx;
                }
                if (common == node_pfx.len) {
                    const bit = prefix.getBit(common);
                    cur_ptr = if (bit == 0) &self.nodes[idx].left else &self.nodes[idx].right;
                    continue;
                }
                if (common == prefix.len) {
                    const new_idx = self.allocNode(prefix);
                    if (new_idx == NO_NODE) return NO_NODE;
                    const bit = node_pfx.getBit(common);
                    if (bit == 0) {
                        self.nodes[new_idx].left = idx;
                    } else {
                        self.nodes[new_idx].right = idx;
                    }
                    cur_ptr.* = new_idx;
                    return new_idx;
                }

                const glue_pfx = if (PrefixT == pfx.Prefix4)
                    pfx.Prefix4.make(prefix.addr, common)
                else
                    pfx.Prefix6.make(prefix.bytes, common);

                const glue_idx = self.allocNode(glue_pfx);
                const leaf_idx = self.allocNode(prefix);
                if (glue_idx == NO_NODE or leaf_idx == NO_NODE) return NO_NODE;

                const new_bit = prefix.getBit(common);
                if (new_bit == 0) {
                    self.nodes[glue_idx].left = leaf_idx;
                    self.nodes[glue_idx].right = idx;
                } else {
                    self.nodes[glue_idx].left = idx;
                    self.nodes[glue_idx].right = leaf_idx;
                }
                cur_ptr.* = glue_idx;
                return leaf_idx;
            }
        }

        fn recomputeBestPath(self: *Self, node: *RibNode) void {
            const old_best = node.best_peer;
            var new_best: i8 = -1;
            var any_present = false;

            for (0..MAX_PEERS) |p| {
                const pr = &node.peers[p];
                if (!pr.present) continue;
                any_present = true;
                // RFC 7115: Drop RPKI-Invalid routes from Loc-RIB eligibility
                if (pr.rov_state.isInvalid()) continue;
                if (new_best < 0 or isPreferred(pr, &node.peers[@intCast(new_best)])) {
                    new_best = @intCast(p);
                }
            }

            node.has_routes = any_present;
            if (new_best != old_best) {
                if (old_best < 0 and new_best >= 0) {
                    self.stats.active_loc_rib_prefixes += 1;
                } else if (old_best >= 0 and new_best < 0) {
                    self.stats.active_loc_rib_prefixes -= 1;
                }
                node.best_peer = new_best;
                self.stats.best_path_changes += 1;
            }
        }

        pub fn announce(self: *Self, prefix: PrefixT, attr: pfx.BgpPathAttr, vrp_trie: *const VrpTrieT) void {
            self.stats.updates_processed += 1;
            const outcome = vrp_trie.validate(prefix, attr.origin_asn);
            switch (outcome.state) {
                .valid => self.stats.rov_valid += 1,
                .not_found => self.stats.rov_not_found += 1,
                .invalid_asn => self.stats.rov_invalid_asn += 1,
                .invalid_length => self.stats.rov_invalid_length += 1,
                .invalid_as0 => self.stats.rov_invalid_as0 += 1,
            }

            const idx = self.findOrInsertNode(prefix);
            if (idx == NO_NODE) return;
            const node = &self.nodes[idx];
            const peer_slot = @as(usize, attr.peer_id % MAX_PEERS);
            node.peers[peer_slot] = .{
                .present = true,
                .rov_state = outcome.state,
                .attr = attr,
            };
            self.recomputeBestPath(node);
        }

        pub fn withdraw(self: *Self, prefix: PrefixT, peer_id: u8) void {
            self.stats.withdrawals_processed += 1;
            var idx = self.root;
            while (idx != NO_NODE) {
                const node = &self.nodes[idx];
                const common = PrefixT.lcp(node.prefix, prefix);
                if (common < node.prefix.len) return;
                if (node.prefix.len == prefix.len) {
                    const slot = @as(usize, peer_id % MAX_PEERS);
                    if (node.peers[slot].present) {
                        node.peers[slot].present = false;
                        self.recomputeBestPath(node);
                    }
                    return;
                }
                const bit = prefix.getBit(node.prefix.len);
                idx = if (bit == 0) node.left else node.right;
            }
        }

        /// Incremental RPKI RTR re-validation: navigate to subtree covered by `roa_pfx`
        /// and re-validate every Adj-RIB-In route under it, triggering Loc-RIB best-path failover.
        pub fn revalidateSubtree(self: *Self, roa_pfx: PrefixT, vrp_trie: *const VrpTrieT) void {
            var idx = self.root;
            while (idx != NO_NODE) {
                const node = &self.nodes[idx];
                if (roa_pfx.covers(node.prefix)) {
                    // Entire subtree rooted at `idx` is covered by `roa_pfx`
                    break;
                }
                if (!node.prefix.covers(roa_pfx)) {
                    // Disjoint subtree: no RIB entries covered by `roa_pfx`
                    return;
                }
                const bit = roa_pfx.getBit(node.prefix.len);
                idx = if (bit == 0) node.left else node.right;
            }
            if (idx == NO_NODE) return;

            // Iterative DFS over covered subtree
            var stack: [256]u32 = undefined;
            var sp: usize = 0;
            stack[sp] = idx;
            sp += 1;

            while (sp > 0) {
                sp -= 1;
                const cur_idx = stack[sp];
                const node = &self.nodes[cur_idx];
                if (node.has_routes) {
                    var changed = false;
                    for (0..MAX_PEERS) |p| {
                        const pr = &node.peers[p];
                        if (!pr.present) continue;
                        self.stats.revalidated_routes += 1;
                        const new_state = vrp_trie.validate(node.prefix, pr.attr.origin_asn).state;
                        if (new_state != pr.rov_state) {
                            pr.rov_state = new_state;
                            self.stats.rtr_state_transitions += 1;
                            changed = true;
                        }
                    }
                    if (changed) {
                        self.recomputeBestPath(node);
                    }
                }
                if (node.right != NO_NODE and sp < stack.len) {
                    stack[sp] = node.right;
                    sp += 1;
                }
                if (node.left != NO_NODE and sp < stack.len) {
                    stack[sp] = node.left;
                    sp += 1;
                }
            }
        }

        /// Lexicographical Loc-RIB FIB walk hashing selected best paths & prefix-length histogram.
        pub fn digestLocRib(self: *const Self, hasher: *std.crypto.hash.Blake3) void {
            var hist: [129]u32 = @splat(0);
            var stack: [256]u32 = undefined;
            var sp: usize = 0;
            if (self.root != NO_NODE) {
                stack[sp] = self.root;
                sp += 1;
            }

            var fib_count: u32 = 0;
            var fib_asn_xor: u64 = 0;
            var fib_pref_sum: u64 = 0;

            while (sp > 0) {
                sp -= 1;
                const cur = stack[sp];
                const node = &self.nodes[cur];
                if (node.best_peer >= 0) {
                    const best = &node.peers[@intCast(node.best_peer)];
                    fib_count += 1;
                    hist[node.prefix.len] += 1;
                    fib_asn_xor ^= (@as(u64, best.attr.origin_asn) *% 0x9e3779b97f4a7c15) ^ @as(u64, node.prefix.len);
                    fib_pref_sum +%= best.attr.local_pref +% best.attr.as_path_len;
                }
                if (node.right != NO_NODE and sp < stack.len) {
                    stack[sp] = node.right;
                    sp += 1;
                }
                if (node.left != NO_NODE and sp < stack.len) {
                    stack[sp] = node.left;
                    sp += 1;
                }
            }

            hasher.update(std.mem.sliceAsBytes(&hist));
            var summary = [_]u64{
                fib_count,
                fib_asn_xor,
                fib_pref_sum,
                self.stats.updates_processed,
                self.stats.withdrawals_processed,
                self.stats.rov_valid,
                self.stats.rov_not_found,
                self.stats.rov_invalid_asn,
                self.stats.rov_invalid_length,
                self.stats.rov_invalid_as0,
                self.stats.best_path_changes,
                self.stats.revalidated_routes,
                self.stats.rtr_state_transitions,
                self.stats.active_loc_rib_prefixes,
            };
            hasher.update(std.mem.sliceAsBytes(&summary));
        }
    };
}
