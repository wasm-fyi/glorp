const std = @import("std");
const sed = @import("sed.zig");
const corpus = @import("corpus.zig");

var g_arena_buf: [256 * 1024]u8 = undefined;

fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    var chk: u64 = 14695981039346656037;

    for (corpus.tasks, 0..) |task, idx| {
        var prog = sed.compileScript(alloc, task.script, task.quiet) catch {
            return 0xDEAD000700000001 +% @as(u64, idx);
        };
        const res = sed.execute(alloc, &prog, task.input) catch {
            return 0xDEAD000700000010 +% @as(u64, idx);
        };

        // Sanity checks per task
        if (idx == 0 and std.mem.indexOf(u8, res.output, "\\") != null) return 0xDEAD000700000020;
        if (idx == 1 and std.mem.indexOf(u8, res.output, "trace") != null) return 0xDEAD000700000021;
        if (idx == 2 and !std.mem.startsWith(u8, res.output, "zeta\n")) return 0xDEAD000700000022;
        if (idx == 3 and std.mem.indexOf(u8, res.output, "cpu=84\n") == null) return 0xDEAD000700000023;

        chk = fnv64(chk, res.lines_read);
        chk = fnv64(chk, res.cmds_exec);
        chk = fnv64(chk, res.subst_count);
        chk = fnv64(chk, res.output.len);
        chk = std.hash.Fnv1a_64.hash(res.output) ^ (chk *% 1099511628211);
    }

    return chk;
}
