const std = @import("std");

pub const Hypergraph = struct {
    num_cells: u32,
    num_nets: u32,
    cell_weight: []u32,
    net_weight: []u32,
    net_head: []u32,
    net_pins: []u32,
    cell_head: []u32,
    cell_nets: []u32,
    total_weight: u32,
    max_cell_weight: u32,
    max_gain: i32,

    pub fn build(
        alloc: std.mem.Allocator,
        num_cells: u32,
        cell_weights: []const u32,
        raw_nets: []const []const u32,
        net_weights: []const u32,
    ) !Hypergraph {
        const num_nets: u32 = @intCast(raw_nets.len);
        const cw = try alloc.alloc(u32, num_cells);
        @memcpy(cw, cell_weights);
        const nw = try alloc.alloc(u32, num_nets);
        @memcpy(nw, net_weights);

        var total_weight: u32 = 0;
        var max_cw: u32 = 0;
        for (cw) |w| {
            total_weight += w;
            if (w > max_cw) max_cw = w;
        }

        // Deduplicate pins per net using a stamp array
        const seen = try alloc.alloc(u32, num_cells);
        @memset(seen, std.math.maxInt(u32));
        const net_head = try alloc.alloc(u32, num_nets + 1);
        const cell_deg = try alloc.alloc(u32, num_cells);
        @memset(cell_deg, 0);
        const cell_wdeg = try alloc.alloc(u32, num_cells);
        @memset(cell_wdeg, 0);

        var total_pins: u32 = 0;
        for (raw_nets, 0..) |pins, ni| {
            net_head[ni] = total_pins;
            const nid: u32 = @intCast(ni);
            var unique_cnt: u32 = 0;
            for (pins) |c| {
                if (seen[c] != nid) {
                    seen[c] = nid;
                    unique_cnt += 1;
                    cell_deg[c] += 1;
                    cell_wdeg[c] += nw[ni];
                }
            }
            if (unique_cnt >= 2) {
                total_pins += unique_cnt;
            } else {
                // Undo single-pin or empty net from cell_deg/wdeg
                for (pins) |c| {
                    if (seen[c] == nid) {
                        seen[c] = std.math.maxInt(u32);
                        cell_deg[c] -= 1;
                        cell_wdeg[c] -= nw[ni];
                    }
                }
            }
        }
        net_head[num_nets] = total_pins;

        const net_pins = try alloc.alloc(u32, total_pins);
        @memset(seen, std.math.maxInt(u32));
        var pin_cursor: u32 = 0;
        for (raw_nets, 0..) |pins, ni| {
            const nid: u32 = @intCast(ni);
            const expected_cnt = net_head[ni + 1] - net_head[ni];
            if (expected_cnt == 0) continue;
            for (pins) |c| {
                if (seen[c] != nid) {
                    seen[c] = nid;
                    net_pins[pin_cursor] = c;
                    pin_cursor += 1;
                }
            }
        }

        const cell_head = try alloc.alloc(u32, num_cells + 1);
        var csum: u32 = 0;
        for (0..num_cells) |ci| {
            cell_head[ci] = csum;
            csum += cell_deg[ci];
        }
        cell_head[num_cells] = csum;

        const cell_nets = try alloc.alloc(u32, csum);
        const c_cursor = try alloc.alloc(u32, num_cells);
        @memcpy(c_cursor, cell_head[0..num_cells]);

        for (0..num_nets) |ni| {
            const nid: u32 = @intCast(ni);
            for (net_head[ni]..net_head[ni + 1]) |pi| {
                const c = net_pins[pi];
                cell_nets[c_cursor[c]] = nid;
                c_cursor[c] += 1;
            }
        }

        var max_gain: u32 = 1;
        for (cell_wdeg) |wd| {
            if (wd > max_gain) max_gain = wd;
        }

        return .{
            .num_cells = num_cells,
            .num_nets = num_nets,
            .cell_weight = cw,
            .net_weight = nw,
            .net_head = net_head,
            .net_pins = net_pins,
            .cell_head = cell_head,
            .cell_nets = cell_nets,
            .total_weight = total_weight,
            .max_cell_weight = max_cw,
            .max_gain = @intCast(max_gain),
        };
    }

    pub fn exactCutCost(self: *const Hypergraph, side: []const u8) u64 {
        var cut: u64 = 0;
        for (0..self.num_nets) |ni| {
            const s = self.net_head[ni];
            const e = self.net_head[ni + 1];
            if (s == e) continue;
            var has0 = false;
            var has1 = false;
            for (s..e) |pi| {
                if (side[self.net_pins[pi]] == 0) {
                    has0 = true;
                } else {
                    has1 = true;
                }
                if (has0 and has1) {
                    cut += self.net_weight[ni];
                    break;
                }
            }
        }
        return cut;
    }
};
