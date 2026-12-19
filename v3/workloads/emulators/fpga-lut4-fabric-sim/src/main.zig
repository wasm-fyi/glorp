const std = @import("std");
const fabric = @import("fabric.zig");
const ew = @import("event_wheel.zig");
const netlist = @import("netlist.zig");

const Sha256 = std.crypto.hash.sha2.Sha256;
const Wyhash = std.hash.Wyhash;

// Static fabric and event wheel in Wasm 3.0 memory64 (reset each benchmark() call -> idempotent)
var fab: fabric.Fabric = undefined;
var wheel: ew.EventWheel = undefined;
var ev_buf: [512]ew.SimEvent = undefined;
var latched_clbs: [fabric.NUM_CLBS]u16 = undefined;

pub export fn benchmark() u64 {
    fab.reset();
    wheel.reset();
    netlist.synthesizeNetlist(&fab, &wheel);

    var cycle: u32 = 0;
    const total_ticks: u32 = 242;

    while (wheel.current_tick <= total_ticks) : (wheel.advance()) {
        // Drain combinational & clock events for this tick
        var delta_iters: usize = 0;
        while (delta_iters < 6) : (delta_iters += 1) {
            const n = wheel.drainCurrent(&ev_buf);
            if (n == 0) break;

            for (0..n) |i| {
                const ev = ev_buf[i];
                switch (ev.kind) {
                    .eval_clb => {
                        if (fab.evalClbComb(ev.target)) {
                            ew.scheduleFanout(&wheel, &fab, ev.target, 1);
                        }
                    },
                    .clk_edge => {
                        const domain: u1 = @truncate(ev.payload & 1);
                        netlist.driveBramPorts(&fab, cycle);
                        const changed = fab.clockDomainEdge(domain, &latched_clbs);
                        for (0..changed) |ci| {
                            const cid = latched_clbs[ci];
                            if (fab.evalClbComb(cid)) {
                                ew.scheduleFanout(&wheel, &fab, cid, 1);
                            }
                        }
                        cycle += 1;
                    },
                    .bram_sync => {},
                }
            }
        }
    }

    // Strict invariants proving 4-LUTs, carry chains, switchboxes, DFFs, and dual-port BRAMs ran
    if (fab.stats.lut_evals < 50_000 or
        fab.stats.carry_props < 20_000 or
        fab.stats.sb_routes < 50_000 or
        fab.stats.ff_captures < 50_000 or
        fab.stats.bram_reads < 1_000 or
        fab.stats.bram_writes < 300)
    {
        @trap();
    }

    var sha = Sha256.init(.{});
    // Hash all CLB states
    sha.update(std.mem.sliceAsBytes(&fab.state));
    // Hash BRAM memory contents
    for (0..fabric.NUM_BRAMS) |bi| {
        sha.update(std.mem.sliceAsBytes(&fab.brams[bi].mem));
    }

    var stat_buf: [48]u8 = undefined;
    std.mem.writeInt(u64, stat_buf[0..8], fab.stats.lut_evals, .little);
    std.mem.writeInt(u64, stat_buf[8..16], fab.stats.carry_props, .little);
    std.mem.writeInt(u64, stat_buf[16..24], fab.stats.sb_routes, .little);
    std.mem.writeInt(u64, stat_buf[24..32], fab.stats.ff_captures, .little);
    std.mem.writeInt(u64, stat_buf[32..40], fab.stats.bram_reads, .little);
    std.mem.writeInt(u64, stat_buf[40..48], fab.stats.bram_writes, .little);
    sha.update(&stat_buf);

    var digest: [32]u8 = undefined;
    sha.final(&digest);

    var wy = Wyhash.init(0x517CC1B727220A95);
    wy.update(&digest);
    return wy.final();
}
