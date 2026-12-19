const std = @import("std");
const vax = @import("vax.zig");
const exec = @import("exec.zig");
const guest = @import("guest.zig");

const Sha256 = std.crypto.hash.sha2.Sha256;
const Wyhash = std.hash.Wyhash;

// Static 512 KiB guest physical RAM in Wasm 3.0 memory64 (zeroed each call -> 100% idempotent)
var guest_ram: [vax.RAM_SIZE]u8 align(16) = @splat(0);

/// Vectorized SIMD128 byte mixer over an aligned RAM slice to accelerate architectural state hashing.
fn simdFoldRegion(slice: []const u8) u64 {
    var acc: @Vector(4, u32) = @splat(0x9E37_79B9);
    const mult: @Vector(4, u32) = .{ 0x85EB_CA6B, 0xC2B2_AE35, 0x27D4_EB2F, 0x1656_67B1 };
    var i: usize = 0;
    while (i + 16 <= slice.len) : (i += 16) {
        const v: @Vector(4, u32) = @bitCast(slice[i..][0..16].*);
        acc = (acc ^ v) *% mult;
        acc = @select(u32, acc > v, acc +% @as(@Vector(4, u32), @splat(13)), acc ^ @as(@Vector(4, u32), @splat(0x5555_5555)));
    }
    const lo: u64 = @as(u64, acc[0]) | (@as(u64, acc[1]) << 32);
    const hi: u64 = @as(u64, acc[2]) | (@as(u64, acc[3]) << 32);
    return lo ^ (hi *% 0x9E37_79B9_7F4A_7C15);
}

pub export fn benchmark() u64 {
    @memset(&guest_ram, 0);
    guest.populateGuestSystem(&guest_ram);

    var cpu = vax.VaxCpu.init(&guest_ram, guest.CODE_BASE, guest.STACK_TOP);

    var steps: u64 = 0;
    const max_steps: u64 = 250_000;
    while (!cpu.halted and steps < max_steps) : (steps += 1) {
        exec.step(&cpu) catch {
            @trap();
        };
    }

    // Strict invariants proving all VAX subsystems ran cleanly
    if (!cpu.halted or
        cpu.calls_count < 30 or
        cpu.calls_count != cpu.ret_count or
        cpu.insque_count != guest.QUEUE_NODE_COUNT or
        cpu.remque_count != guest.QUEUE_NODE_COUNT / 2 or
        cpu.poly_count != guest.POLY_SAMPLES * 2 or
        cpu.indexed_spec_count < 500 or
        cpu.string_count < 2)
    {
        @trap();
    }

    // Verify sorted array invariant produced by recursive CALLS Quicksort
    var prev = std.mem.readInt(i32, guest_ram[guest.SORT_ARRAY_ADDR..][0..4], .little);
    for (1..guest.SORT_LEN) |i| {
        const cur = std.mem.readInt(i32, guest_ram[guest.SORT_ARRAY_ADDR + i * 4 ..][0..4], .little);
        if (cur < prev) @trap();
        prev = cur;
    }

    // Verify doubly-linked queue integrity (24 remaining nodes forming valid circular ring)
    var cur_node = std.mem.readInt(u32, guest_ram[guest.QUEUE_HEAD_ADDR..][0..4], .little);
    var walked: u32 = 0;
    while (cur_node != guest.QUEUE_HEAD_ADDR and walked < 100) : (walked += 1) {
        const next_node = std.mem.readInt(u32, guest_ram[cur_node..][0..4], .little);
        const back_of_next = std.mem.readInt(u32, guest_ram[next_node + 4 ..][0..4], .little);
        if (back_of_next != cur_node) @trap();
        cur_node = next_node;
    }
    if (walked != guest.QUEUE_NODE_COUNT / 2) @trap();

    var sha = Sha256.init(.{});
    sha.update(guest_ram[guest.SORT_ARRAY_ADDR .. guest.SORT_ARRAY_ADDR + guest.SORT_LEN * 4]);
    sha.update(guest_ram[guest.QUEUE_HEAD_ADDR .. guest.QUEUE_HEAD_ADDR + 0x1000]);
    sha.update(guest_ram[guest.POLYF_OUT_ADDR .. guest.POLYF_OUT_ADDR + guest.POLY_SAMPLES * 4]);
    sha.update(guest_ram[guest.POLYD_OUT_ADDR .. guest.POLYD_OUT_ADDR + guest.POLY_SAMPLES * 8]);
    sha.update(guest_ram[guest.BITFIELD_DST_ADDR .. guest.BITFIELD_DST_ADDR + 0x810]);

    var telemetry: [80]u8 = undefined;
    std.mem.writeInt(u64, telemetry[0..8], cpu.insn_count, .little);
    std.mem.writeInt(u64, telemetry[8..16], cpu.spec_count, .little);
    std.mem.writeInt(u64, telemetry[16..24], cpu.indexed_spec_count, .little);
    std.mem.writeInt(u64, telemetry[24..32], cpu.calls_count, .little);
    std.mem.writeInt(u64, telemetry[32..40], cpu.insque_count, .little);
    std.mem.writeInt(u64, telemetry[40..48], cpu.remque_count, .little);
    std.mem.writeInt(u64, telemetry[48..56], cpu.poly_count, .little);
    std.mem.writeInt(u64, telemetry[56..64], cpu.string_count, .little);
    std.mem.writeInt(u64, telemetry[64..72], simdFoldRegion(guest_ram[0x20000..0x27000]), .little);
    std.mem.writeInt(u64, telemetry[72..80], cpu.psl, .little);
    sha.update(&telemetry);

    var digest: [32]u8 = undefined;
    sha.final(&digest);

    var wy = Wyhash.init(0x1178_0780_5641_5833);
    wy.update(&digest);
    for (cpu.r) |reg| {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, reg, .little);
        wy.update(&b);
    }
    return wy.final();
}
