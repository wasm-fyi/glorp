const std = @import("std");
const ber = @import("ber.zig");

pub const MibEntry = struct {
    oid: ber.Oid,
    value: ber.BerValue,
    access_rw: bool,
};

const MAX_CHILDREN: usize = 32;
const MAX_NODES: usize = 512;
const MAX_PREFIX: usize = 16;

pub const RadixNode = struct {
    prefix: [MAX_PREFIX]u32 = @splat(0),
    prefix_len: usize = 0,
    has_value: bool = false,
    value: ber.BerValue = .null_val,
    access_rw: bool = false,
    children: [MAX_CHILDREN]u16 = @splat(0),
    child_count: usize = 0,
};

pub const MibRadixTree = struct {
    nodes: [MAX_NODES]RadixNode = @splat(.{}),
    node_count: usize = 1,
    string_pool: [8192]u8 = @splat(0),
    string_used: usize = 0,

    pub fn init() MibRadixTree {
        return .{};
    }

    fn allocNode(self: *MibRadixTree) u16 {
        const idx: u16 = @intCast(self.node_count);
        self.nodes[idx] = .{};
        self.node_count += 1;
        return idx;
    }

    fn internStr(self: *MibRadixTree, s: []const u8) []const u8 {
        const dst = self.string_pool[self.string_used .. self.string_used + s.len];
        @memcpy(dst, s);
        self.string_used += s.len;
        return dst;
    }

    pub fn insert(self: *MibRadixTree, oid_arcs: []const u32, val: ber.BerValue, rw: bool) void {
        const stored_val: ber.BerValue = switch (val) {
            .octet_string => |s| .{ .octet_string = self.internStr(s) },
            else => val,
        };
        var node_idx: u16 = 0;
        var rest = oid_arcs;

        while (true) {
            if (rest.len == 0) {
                self.nodes[node_idx].has_value = true;
                self.nodes[node_idx].value = stored_val;
                self.nodes[node_idx].access_rw = rw;
                return;
            }

            const first_arc = rest[0];
            var found_pos: ?usize = null;
            const c_count = self.nodes[node_idx].child_count;
            for (0..c_count) |i| {
                const cid = self.nodes[node_idx].children[i];
                if (self.nodes[cid].prefix[0] == first_arc) {
                    found_pos = i;
                    break;
                }
            }

            if (found_pos == null) {
                const new_id = self.allocNode();
                var rem = rest;
                var cur = new_id;
                while (rem.len > MAX_PREFIX) {
                    @memcpy(self.nodes[cur].prefix[0..MAX_PREFIX], rem[0..MAX_PREFIX]);
                    self.nodes[cur].prefix_len = MAX_PREFIX;
                    const next_id = self.allocNode();
                    self.nodes[cur].children[0] = next_id;
                    self.nodes[cur].child_count = 1;
                    cur = next_id;
                    rem = rem[MAX_PREFIX..];
                }
                @memcpy(self.nodes[cur].prefix[0..rem.len], rem);
                self.nodes[cur].prefix_len = rem.len;
                self.nodes[cur].has_value = true;
                self.nodes[cur].value = stored_val;
                self.nodes[cur].access_rw = rw;

                self.insertChildSorted(node_idx, new_id);
                return;
            }

            const child_pos = found_pos.?;
            const child_id = self.nodes[node_idx].children[child_pos];
            const child_plen = self.nodes[child_id].prefix_len;
            const max_common = @min(child_plen, rest.len);
            var common: usize = 0;
            while (common < max_common and self.nodes[child_id].prefix[common] == rest[common]) {
                common += 1;
            }

            if (common == child_plen) {
                node_idx = child_id;
                rest = rest[common..];
                continue;
            }

            // Split child_id at `common`
            const split_id = self.allocNode();
            @memcpy(self.nodes[split_id].prefix[0..common], self.nodes[child_id].prefix[0..common]);
            self.nodes[split_id].prefix_len = common;

            const tail_len = child_plen - common;
            var shifted: [MAX_PREFIX]u32 = @splat(0);
            @memcpy(shifted[0..tail_len], self.nodes[child_id].prefix[common..child_plen]);
            @memcpy(self.nodes[child_id].prefix[0..tail_len], shifted[0..tail_len]);
            self.nodes[child_id].prefix_len = tail_len;

            self.nodes[node_idx].children[child_pos] = split_id;
            self.insertChildSorted(split_id, child_id);

            rest = rest[common..];
            node_idx = split_id;
        }
    }

    fn insertChildSorted(self: *MibRadixTree, parent_id: u16, new_child_id: u16) void {
        const key = self.nodes[new_child_id].prefix[0];
        const count = self.nodes[parent_id].child_count;
        var pos: usize = count;
        while (pos > 0) {
            const prev_id = self.nodes[parent_id].children[pos - 1];
            if (self.nodes[prev_id].prefix[0] <= key) break;
            self.nodes[parent_id].children[pos] = prev_id;
            pos -= 1;
        }
        self.nodes[parent_id].children[pos] = new_child_id;
        self.nodes[parent_id].child_count = count + 1;
    }

    pub fn get(self: *const MibRadixTree, oid_arcs: []const u32) ?MibEntry {
        var node_idx: u16 = 0;
        var rest = oid_arcs;
        while (rest.len > 0) {
            const first = rest[0];
            var next_id: ?u16 = null;
            const c_count = self.nodes[node_idx].child_count;
            for (0..c_count) |i| {
                const cid = self.nodes[node_idx].children[i];
                if (self.nodes[cid].prefix[0] == first) {
                    next_id = cid;
                    break;
                }
            }
            if (next_id == null) return null;
            const cid = next_id.?;
            const plen = self.nodes[cid].prefix_len;
            if (rest.len < plen) return null;
            if (!std.mem.eql(u32, rest[0..plen], self.nodes[cid].prefix[0..plen])) return null;
            node_idx = cid;
            rest = rest[plen..];
        }
        if (!self.nodes[node_idx].has_value) return null;
        return MibEntry{
            .oid = ber.Oid.fromSlice(oid_arcs),
            .value = self.nodes[node_idx].value,
            .access_rw = self.nodes[node_idx].access_rw,
        };
    }

    fn collectLeftmost(self: *const MibRadixTree, start_id: u16, acc_arcs: *[ber.MAX_OID_ARCS]u32, acc_len: usize) ?MibEntry {
        var nid = start_id;
        var len = acc_len;
        while (true) {
            const plen = self.nodes[nid].prefix_len;
            if (len + plen > ber.MAX_OID_ARCS) return null;
            @memcpy(acc_arcs[len .. len + plen], self.nodes[nid].prefix[0..plen]);
            len += plen;
            if (self.nodes[nid].has_value) {
                return MibEntry{
                    .oid = ber.Oid.fromSlice(acc_arcs[0..len]),
                    .value = self.nodes[nid].value,
                    .access_rw = self.nodes[nid].access_rw,
                };
            }
            if (self.nodes[nid].child_count == 0) return null;
            nid = self.nodes[nid].children[0];
        }
    }

    pub fn getNext(self: *const MibRadixTree, target: []const u32) ?MibEntry {
        var acc: [ber.MAX_OID_ARCS]u32 = @splat(0);
        return self.getNextRec(0, target, &acc, 0, true);
    }

    fn getNextRec(
        self: *const MibRadixTree,
        node_idx: u16,
        target: []const u32,
        acc: *[ber.MAX_OID_ARCS]u32,
        acc_len: usize,
        strict_gt: bool,
    ) ?MibEntry {
        const c_count = self.nodes[node_idx].child_count;
        if (target.len == 0) {
            // We matched target exactly at `node_idx`. Next key is leftmost in children.
            for (0..c_count) |i| {
                const cid = self.nodes[node_idx].children[i];
                if (self.collectLeftmost(cid, acc, acc_len)) |found| return found;
            }
            return null;
        }

        const t0 = target[0];
        for (0..c_count) |i| {
            const cid = self.nodes[node_idx].children[i];
            const p = self.nodes[cid].prefix[0..self.nodes[cid].prefix_len];
            if (p[0] < t0) continue;
            if (p[0] > t0) {
                return self.collectLeftmost(cid, acc, acc_len);
            }

            // p[0] == t0: compare prefix against target
            const min_l = @min(p.len, target.len);
            var diff: usize = 0;
            while (diff < min_l and p[diff] == target[diff]) : (diff += 1) {}

            if (diff < min_l) {
                if (p[diff] > target[diff]) {
                    return self.collectLeftmost(cid, acc, acc_len);
                }
                // p[diff] < target[diff]: subtree is strictly smaller than target; continue to next sibling
                continue;
            }

            // One is prefix of the other
            if (target.len <= p.len) {
                if (target.len < p.len or !strict_gt) {
                    return self.collectLeftmost(cid, acc, acc_len);
                }
                // target == p exactly: descend strictly after cid
                if (acc_len + p.len <= ber.MAX_OID_ARCS) {
                    @memcpy(acc[acc_len .. acc_len + p.len], p);
                    if (self.getNextRec(cid, &.{}, acc, acc_len + p.len, true)) |found| {
                        return found;
                    }
                }
            } else {
                // target is longer than p and starts with p
                if (acc_len + p.len <= ber.MAX_OID_ARCS) {
                    @memcpy(acc[acc_len .. acc_len + p.len], p);
                    if (self.getNextRec(cid, target[p.len..], acc, acc_len + p.len, strict_gt)) |found| {
                        return found;
                    }
                }
            }
        }
        return null;
    }

    pub fn populateDefaultMib(self: *MibRadixTree) void {
        // SNMPv2-MIB system scalars: 1.3.6.1.2.1.1.{1..7}.0
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 1, 1, 0 }, .{ .octet_string = "glorp-core-router-v3.2" }, false);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 1, 2, 0 }, .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 4, 1, 51200, 1, 1 }) }, false);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 1, 3, 0 }, .{ .timeticks = 84920145 }, false);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 1, 4, 0 }, .{ .octet_string = "noc@glorp.example" }, true);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 1, 5, 0 }, .{ .octet_string = "edge-gw-01.us-west" }, true);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 1, 6, 0 }, .{ .octet_string = "Rack B4 / SJC" }, true);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 1, 7, 0 }, .{ .integer = 78 }, false);

        // IF-MIB: 1.3.6.1.2.1.2.1.0 (ifNumber = 16)
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 2, 1, 0 }, .{ .integer = 16 }, false);
        const if_names = [_][]const u8{
            "eth0", "eth1", "eth2", "eth3", "xe-0/0/0", "xe-0/0/1", "xe-0/0/2", "xe-0/0/3",
            "et-1/0/0", "et-1/0/1", "lo0", "vlan100", "vlan200", "wg0", "vxlan10", "tun0",
        };
        for (1..17) |idx| {
            const idx_u32: u32 = @intCast(idx);
            self.insert(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 1, idx_u32 }, .{ .integer = @intCast(idx) }, false);
            self.insert(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 2, idx_u32 }, .{ .octet_string = if_names[idx - 1] }, false);
            self.insert(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 3, idx_u32 }, .{ .integer = if (idx == 11) 24 else 6 }, false);
            self.insert(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 4, idx_u32 }, .{ .integer = if (idx <= 8) 1500 else 9000 }, false);
            self.insert(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 5, idx_u32 }, .{ .gauge32 = if (idx <= 4) 1_000_000_000 else 4_294_967_295 }, false);
            self.insert(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 7, idx_u32 }, .{ .integer = 1 }, true);
            self.insert(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 8, idx_u32 }, .{ .integer = if (idx == 16) 2 else 1 }, false);
            self.insert(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 10, idx_u32 }, .{ .counter32 = @as(u32, @truncate(idx_u32 *% 9482173)) }, false);
            self.insert(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 16, idx_u32 }, .{ .counter32 = @as(u32, @truncate(idx_u32 *% 6172831)) }, false);
        }

        // IP-MIB & TCP-MIB & UDP-MIB
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 4, 1, 0 }, .{ .integer = 1 }, true);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 4, 2, 0 }, .{ .integer = 64 }, true);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 4, 20, 1, 1, 10, 0, 1, 1 }, .{ .ip_address = .{ 10, 0, 1, 1 } }, false);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 4, 20, 1, 2, 10, 0, 1, 1 }, .{ .integer = 1 }, false);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 4, 20, 1, 3, 10, 0, 1, 1 }, .{ .ip_address = .{ 255, 255, 255, 0 } }, false);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 6, 5, 0 }, .{ .counter32 = 41205 }, false);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 6, 9, 0 }, .{ .gauge32 = 1284 }, false);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 6, 19, 0 }, .{ .counter64 = 9823412093812 }, false);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 7, 1, 0 }, .{ .counter32 = 7719204 }, false);
        self.insert(&.{ 1, 3, 6, 1, 2, 1, 7, 8, 0 }, .{ .counter64 = 112233445566 }, false);

        // SNMPv3 Engine & USM stats
        self.insert(&.{ 1, 3, 6, 1, 6, 3, 10, 2, 1, 1, 0 }, .{ .octet_string = "\x80\x00\x1f\x88\x80\xde\xad\xbe\xef" }, false);
        self.insert(&.{ 1, 3, 6, 1, 6, 3, 10, 2, 1, 2, 0 }, .{ .integer = 14 }, false);
        self.insert(&.{ 1, 3, 6, 1, 6, 3, 10, 2, 1, 3, 0 }, .{ .integer = 43210 }, false);
        self.insert(&.{ 1, 3, 6, 1, 6, 3, 15, 1, 1, 5, 0 }, .{ .counter32 = 0 }, false);
    }
};
