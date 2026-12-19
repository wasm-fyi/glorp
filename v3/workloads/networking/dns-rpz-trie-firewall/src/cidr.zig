const std = @import("std");
const rpz = @import("rpz.zig");

pub const CidrNode = extern struct {
    child: [2]i32,
    action: u8,
    trigger: u8,
    pad: u16,
    rule_id: u32,
};

pub const MAX_CIDR_NODES: usize = 65_536; // 1 MiB

pub const CidrRadixTrie = struct {
    nodes: []CidrNode,
    count: u32,

    pub fn init(alloc: std.mem.Allocator) !CidrRadixTrie {
        const nodes = try alloc.alloc(CidrNode, MAX_CIDR_NODES);
        nodes[0] = .{
            .child = .{ -1, -1 },
            .action = 0,
            .trigger = 0,
            .pad = 0,
            .rule_id = 0,
        };
        return .{
            .nodes = nodes,
            .count = 1,
        };
    }

    pub fn insertV4(
        self: *CidrRadixTrie,
        addr: u32,
        prefix_len: u8,
        trigger: rpz.Trigger,
        action: rpz.Action,
        rule_id: u32,
    ) void {
        var cur: usize = 0;
        const plen: u8 = @min(prefix_len, 32);
        for (0..plen) |bit_idx| {
            const shift: u5 = @intCast(31 - bit_idx);
            const bit: usize = @intCast((addr >> shift) & 1);
            if (self.nodes[cur].child[bit] < 0) {
                if (self.count >= MAX_CIDR_NODES) return;
                const nid = self.count;
                self.count += 1;
                self.nodes[nid] = .{
                    .child = .{ -1, -1 },
                    .action = 0,
                    .trigger = 0,
                    .pad = 0,
                    .rule_id = 0,
                };
                self.nodes[cur].child[bit] = @intCast(nid);
            }
            cur = @intCast(self.nodes[cur].child[bit]);
        }
        self.nodes[cur].action = @intFromEnum(action);
        self.nodes[cur].trigger = @intFromEnum(trigger);
        self.nodes[cur].rule_id = rule_id;
    }

    pub fn lookupV4(self: *const CidrRadixTrie, addr: u32, default_trigger: rpz.Trigger) rpz.Decision {
        var cur: usize = 0;
        var best = rpz.Decision{
            .trigger = default_trigger,
            .action = .none,
            .rule_id = 0,
            .cname_id = 0,
        };
        if (self.nodes[0].action != 0) {
            best = .{
                .trigger = @enumFromInt(self.nodes[0].trigger),
                .action = @enumFromInt(self.nodes[0].action),
                .rule_id = self.nodes[0].rule_id,
                .cname_id = 0,
            };
        }
        for (0..32) |bit_idx| {
            const shift: u5 = @intCast(31 - bit_idx);
            const bit: usize = @intCast((addr >> shift) & 1);
            const nxt = self.nodes[cur].child[bit];
            if (nxt < 0) break;
            cur = @intCast(nxt);
            if (self.nodes[cur].action != 0) {
                best = .{
                    .trigger = @enumFromInt(self.nodes[cur].trigger),
                    .action = @enumFromInt(self.nodes[cur].action),
                    .rule_id = self.nodes[cur].rule_id,
                    .cname_id = 0,
                };
            }
        }
        return best;
    }
};
