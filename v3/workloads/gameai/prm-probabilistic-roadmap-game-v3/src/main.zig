const std = @import("std");
const col = @import("collision.zig");
const rm = @import("roadmap.zig");
const astar = @import("astar.zig");

/// Deterministic 2 MiB arena in wasm64 linear memory, reset every benchmark() invocation.
var g_arena_buf: [2 * 1024 * 1024]u8 align(32) = undefined;

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    col.prm_mem_reset();

    const arena = col.Arena.build(alloc) catch return 0;
    const roadmap = rm.buildRoadmap(alloc, arena, 460, 10) catch return 0;

    // 24 multi-query start/goal pairs spanning wings, narrow doors, and courtyard baffles
    const queries = [_][2]col.Vec2{
        .{ .{ .x = 8.0, .y = 10.0 }, .{ .x = 110.0, .y = 12.0 } },
        .{ .{ .x = 8.0, .y = 80.0 }, .{ .x = 112.0, .y = 82.0 } },
        .{ .{ .x = 10.0, .y = 48.0 }, .{ .x = 108.0, .y = 38.0 } },
        .{ .{ .x = 26.0, .y = 12.0 }, .{ .x = 90.0, .y = 70.0 } },
        .{ .{ .x = 12.0, .y = 22.0 }, .{ .x = 65.0, .y = 80.0 } },
        .{ .{ .x = 44.0, .y = 32.0 }, .{ .x = 92.0, .y = 16.0 } },
        .{ .{ .x = 42.0, .y = 58.0 }, .{ .x = 110.0, .y = 72.0 } },
        .{ .{ .x = 28.0, .y = 76.0 }, .{ .x = 72.0, .y = 12.0 } },
        .{ .{ .x = 7.0, .y = 66.0 }, .{ .x = 88.0, .y = 50.0 } },
        .{ .{ .x = 112.0, .y = 20.0 }, .{ .x = 10.0, .y = 82.0 } },
        .{ .{ .x = 48.0, .y = 10.0 }, .{ .x = 68.0, .y = 82.0 } },
        .{ .{ .x = 68.0, .y = 12.0 }, .{ .x = 48.0, .y = 82.0 } },
        .{ .{ .x = 25.0, .y = 50.0 }, .{ .x = 95.0, .y = 42.0 } },
        .{ .{ .x = 6.0, .y = 8.0 }, .{ .x = 114.0, .y = 84.0 } },
        .{ .{ .x = 114.0, .y = 8.0 }, .{ .x = 6.0, .y = 84.0 } },
        .{ .{ .x = 30.0, .y = 30.0 }, .{ .x = 86.0, .y = 64.0 } },
        .{ .{ .x = 50.0, .y = 52.0 }, .{ .x = 110.0, .y = 52.0 } },
        .{ .{ .x = 28.0, .y = 18.0 }, .{ .x = 76.0, .y = 42.0 } },
        .{ .{ .x = 76.0, .y = 78.0 }, .{ .x = 14.0, .y = 14.0 } },
        .{ .{ .x = 92.0, .y = 10.0 }, .{ .x = 42.0, .y = 78.0 } },
        .{ .{ .x = 18.0, .y = 72.0 }, .{ .x = 106.0, .y = 16.0 } },
        .{ .{ .x = 64.0, .y = 34.0 }, .{ .x = 12.0, .y = 46.0 } },
        .{ .{ .x = 40.0, .y = 48.0 }, .{ .x = 92.0, .y = 80.0 } },
        .{ .{ .x = 88.0, .y = 26.0 }, .{ .x = 24.0, .y = 6.0 } },
    };

    var hasher = std.crypto.hash.Blake3.init(.{});
    var header = [2]u64{ roadmap.nodes.len, roadmap.num_edges };
    hasher.update(std.mem.sliceAsBytes(&header));

    for (queries) |q| {
        const res = astar.queryPath(alloc, arena, roadmap, q[0], q[1]) catch return 0;
        var words: [5]u64 = .{
            @intFromBool(res.found),
            @intFromFloat(@round(res.raw_cost * 1000.0)),
            @intFromFloat(@round(res.smoothed_cost * 1000.0)),
            res.expansions,
            res.waypoints,
        };
        hasher.update(std.mem.sliceAsBytes(&words));
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
