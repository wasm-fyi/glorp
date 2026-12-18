const std = @import("std");
const ast = @import("ast.zig");
const infer_mod = @import("infer.zig");
const programs = @import("programs.zig");

var g_heap_buf: [2 * 1024 * 1024]u8 = undefined;

fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    var h: u64 = 14695981039346656037;

    var arena = ast.ExprArena{};
    const suite = programs.buildSuite(&arena, alloc) catch return 0xDEAD_0001;

    for (suite, 0..) |tc, idx| {
        var ctx = infer_mod.InferenceContext.init(alloc) catch return 0xDEAD_0002;
        const res = ctx.infer(&arena, tc.root, null);

        const actual: programs.ExpectedOutcome = if (res) |_| .ok else |err| switch (err) {
            error.OccursCheck => .occurs_check,
            error.TypeMismatch => .type_mismatch,
            error.UnboundVar => .unbound_var,
            error.OutOfMemory => return 0xDEAD_0003,
        };

        if (actual != tc.expected) {
            return 0xDEAD_0100 | (@as(u64, idx) << 8) | @intFromEnum(actual);
        }

        h = fnv64(h, idx);
        h = fnv64(h, @intFromEnum(actual));

        if (res) |tid| {
            var renaming: std.AutoHashMapUnmanaged(u32, u32) = .{};
            var next_canon: u32 = 0;
            h = ctx.uf.canonicalHash(&ctx.pool, tid, &renaming, &next_canon, alloc, h) catch return 0xDEAD_0004;
            h = fnv64(h, next_canon);
        } else |_| {}
    }

    return h;
}
