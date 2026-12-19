const std = @import("std");
const sb = @import("stacked_borrows.zig");
const mir = @import("mir_interp.zig");

var g_state: sb.SBState = .{};
var g_progs: [6]mir.MirProgram = undefined;
var g_ub_log: [16]u64 = @splat(0);
var g_ub_log_len: usize = 0;

export fn mir_run_prog_cb(prog_idx: i32) u64 {
    const idx: usize = @intCast(prog_idx);
    return mir.runMirProgram(&g_state, &g_progs[idx]);
}

export fn mir_on_ub_caught(code: i32, prov: u64) void {
    if (g_ub_log_len < g_ub_log.len) {
        g_ub_log[g_ub_log_len] = (@as(u64, @intCast(code)) << 56) ^ prov;
        g_ub_log_len += 1;
    }
    // Reset call depth after unwinding Wasm frames
    g_state.call_depth = 0;
}

export fn benchmark() u64 {
    sb.ub_reset();
    g_state.reset();
    g_ub_log_len = 0;
    @memset(&g_ub_log, 0);

    g_progs[0] = mir.buildValidMirProgram();
    g_progs[1] = mir.buildAliasingUbProgram();
    g_progs[2] = mir.buildWriteRoUbProgram();
    g_progs[3] = mir.buildUafUbProgram();
    g_progs[4] = mir.buildProtectedPopUbProgram();
    g_progs[5] = mir.buildOobUbProgram();

    var hasher = std.crypto.hash.Blake3.init(.{});
    for (0..6) |i| {
        const res = sb.ub_try_run(@intCast(i));
        hasher.update(std.mem.asBytes(&res));
    }

    // Re-run valid program multiple times with distinct allocs to stress 64-bit provenance & tag stacks
    for (0..12) |_| {
        const r = sb.ub_try_run(0);
        hasher.update(std.mem.asBytes(&r));
    }

    const throws_i64: u64 = @intCast(sb.ub_stat_throws());
    hasher.update(std.mem.asBytes(&throws_i64));
    hasher.update(std.mem.asBytes(&g_ub_log));
    hasher.update(std.mem.asBytes(&g_state.stat_allocs));
    hasher.update(std.mem.asBytes(&g_state.stat_frees));
    hasher.update(std.mem.asBytes(&g_state.stat_reads));
    hasher.update(std.mem.asBytes(&g_state.stat_writes));
    hasher.update(std.mem.asBytes(&g_state.stat_retags));
    hasher.update(std.mem.asBytes(&g_state.stat_items_popped));

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
