const std = @import("std");
const tt_mod = @import("tt.zig");
const dfpn = @import("dfpn.zig");
const puzzles = @import("puzzles.zig");

var heap_buf: [2 * 1024 * 1024]u8 = undefined;

fn fnv1a64(h_in: u64, v: u64) u64 {
    var h = h_in;
    inline for (0..8) |i| {
        const shift: u6 = @intCast(i * 8);
        h ^= (v >> shift) & 0xFF;
        h *%= 1099511628211;
    }
    return h;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var tt = tt_mod.TranspositionTable.init(alloc, 32768) catch return 0xDEAD0001;
    var solver = dfpn.DfpnSolver{ .tt = &tt };

    const suite = puzzles.buildPuzzleSuite();
    var h: u64 = 14695981039346656037;

    for (suite, 0..) |pz, idx| {
        tt.clear();
        var b = pz.board;
        const res = solver.solve(&b, pz.max_depth, 80_000);

        if (pz.expect_mate) {
            if (!res.proved or !res.pv_verified) {
                return 0xDEAD1000 | @as(u64, idx);
            }
        } else {
            if (res.proved) {
                return 0xDEAD2000 | @as(u64, idx);
            }
        }

        h = fnv1a64(h, @as(u64, @intFromBool(res.proved)));
        h = fnv1a64(h, @as(u64, @intFromBool(res.disproved)));
        h = fnv1a64(h, res.nodes);
        h = fnv1a64(h, @as(u64, res.pv_len));
        h = fnv1a64(h, tt.hits);
        h = fnv1a64(h, tt.stores);
        for (res.pv[0..res.pv_len]) |m| {
            h = fnv1a64(h, @as(u64, m.raw()));
        }
    }

    return h;
}
