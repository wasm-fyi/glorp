const std = @import("std");
const mmu_mod = @import("mmu.zig");
const cpu_mod = @import("cpu.zig");
const asm_mod = @import("assembler.zig");

const Sha256 = std.crypto.hash.sha2.Sha256;
const Wyhash = std.hash.Wyhash;

// Static 2 MiB physical RAM buffer in Wasm 3.0 memory64 (reset each call -> 100% idempotent!)
var guest_ram: [mmu_mod.RAM_SIZE]u8 align(16) = @splat(0);

pub export fn benchmark() u64 {
    @memset(&guest_ram, 0);
    asm_mod.loadGuestSystem(&guest_ram);

    var cpu = cpu_mod.Cpu.init(&guest_ram, asm_mod.PA_M_BOOT);

    var steps: u64 = 0;
    const max_steps: u64 = 500_000;
    while (!cpu.halted and steps < max_steps) : (steps += 1) {
        cpu.step();
    }

    // Strict runtime invariants proving Sv39 demand-paging, RVC, RV64M, RV64A, and ECALL all ran!
    if (!cpu.halted or
        cpu.rvc_count < 1000 or
        cpu.mul_div_count < 500 or
        cpu.amo_count < 200 or
        cpu.lr_sc_count < 100 or
        cpu.page_faults < (asm_mod.DEMAND_PAGES - 1) or
        cpu.ecalls < asm_mod.DEMAND_PAGES or
        cpu.mmu.tlb_hits < 1000)
    {
        @trap();
    }

    // Hash architectural state + demand-mapped guest RAM pages using Zig std Sha256 & Wyhash
    var sha = Sha256.init(.{});
    sha.update(guest_ram[0x40000..0x40200]); // Page 0
    sha.update(guest_ram[0x50000..0x57200]); // Demand-mapped pages 1..7

    var meta_buf: [64]u8 = undefined;
    std.mem.writeInt(u64, meta_buf[0..8], cpu.x[10], .little);
    std.mem.writeInt(u64, meta_buf[8..16], cpu.instr_count, .little);
    std.mem.writeInt(u64, meta_buf[16..24], cpu.rvc_count, .little);
    std.mem.writeInt(u64, meta_buf[24..32], cpu.mul_div_count, .little);
    std.mem.writeInt(u64, meta_buf[32..40], cpu.amo_count, .little);
    std.mem.writeInt(u64, meta_buf[40..48], cpu.page_faults, .little);
    std.mem.writeInt(u64, meta_buf[48..56], cpu.mmu.tlb_hits, .little);
    std.mem.writeInt(u64, meta_buf[56..64], cpu.mmu.tlb_misses, .little);
    sha.update(&meta_buf);

    var digest: [32]u8 = undefined;
    sha.final(&digest);

    var wy = Wyhash.init(0x9E37_79B9_7F4A_7C15);
    wy.update(&digest);
    for (cpu.x) |reg| {
        var b: [8]u8 = undefined;
        std.mem.writeInt(u64, &b, reg, .little);
        wy.update(&b);
    }
    return wy.final();
}
