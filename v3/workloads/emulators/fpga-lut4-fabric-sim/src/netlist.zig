const std = @import("std");
const fabric = @import("fabric.zig");
const ew = @import("event_wheel.zig");

const Fabric = fabric.Fabric;
const EventWheel = ew.EventWheel;

// Classic 4-LUT truth tables
const LUT_XOR2: u16 = 0x6666; // i0 ^ i1
const LUT_AND2: u16 = 0x8888; // i0 & i1
const LUT_OR2: u16 = 0xEEEE;  // i0 | i1
const LUT_MAJ3: u16 = 0xE8E8; // (i0&i1)|(i1&i2)|(i0&i2)
const LUT_MUX2: u16 = 0xCACA; // i2 ? i1 : i0
const LUT_INV0: u16 = 0x5555; // ~i0
const LUT_XOR3: u16 = 0x9696; // i0 ^ i1 ^ i2
const LUT_XOR4: u16 = 0x6996; // i0 ^ i1 ^ i2 ^ i3

/// Synthesize a multi-module FPGA netlist onto the 64x64 CLB fabric:
///   1. Columns x=4..11, y=0..63: 32-bit pipelined ripple-carry counters & ALU chains
///      using fast vertical carry chains across clk_sys (domain 0).
///   2. Columns x=16..31, y=8..39: 16-stage Galois LFSR + 4-LUT combinational hash mixer
///      routed via switchboxes on clk_io (domain 1).
///   3. Columns x=36..55, y=4..59: Switchbox mesh network + CRC-16 folding array
///      bridging clk_sys and clk_io via dual-port BRAMs 0..15.
pub fn synthesizeNetlist(fab: *Fabric, wheel: *EventWheel) void {
    // 1. Vertical carry-chain ALU columns (x = 4..11, y = 0..63)
    for (4..12) |x| {
        for (0..64) |y| {
            const idx = Fabric.clbIndex(x, y);
            const c = &fab.cfg[idx];
            c.active = true;
            for (0..4) |b| {
                c.bles[b] = .{
                    // LUT computes A ^ B (with B from east/west or feedback)
                    .lut_mask = if (((x + y + b) & 1) == 0) LUT_XOR2 else LUT_XOR3,
                    .in_src = .{
                        @intCast((b + 1) & 3), // local feedback
                        @intCast(4 + ((b + x) % 6)), // switchbox track
                        12, // west neighbor comb_out
                        15, // const 1
                    },
                    .use_carry = true,
                    .use_ff = true,
                    .clk_domain = 0,
                    .carry_gen_mask = LUT_AND2,
                };
            }
            for (0..fabric.TRACKS) |t| {
                c.sb.out_mux[t] = if (t < 4) @intCast(t) else @intCast(4 + ((t + 1) % 6));
                c.sb.dir_mask[t & 3] = 0x0F;
            }
            c.fanout_clb[0] = Fabric.clbIndex(x, (y + 63) & 63); // carry chain goes North (y-1)
            c.fanout_clb[1] = Fabric.clbIndex(x + 1, y);
            c.fanout_count = 2;

            // Seed non-zero initial flip-flop state
            fab.state[idx].ff_q[0] = @truncate((x ^ y) & 1);
            fab.state[idx].ff_q[2] = @truncate(((x + 1) ^ (y >> 1)) & 1);
            wheel.push(1, .eval_clb, idx, 0);
        }
    }

    // 2. Galois LFSR + switchbox mesh on clk_io (x = 16..31, y = 8..39)
    for (16..32) |x| {
        for (8..40) |y| {
            const idx = Fabric.clbIndex(x, y);
            const c = &fab.cfg[idx];
            c.active = true;
            for (0..4) |b| {
                const mask: u16 = switch ((x + y + b) & 3) {
                    0 => LUT_XOR4,
                    1 => LUT_MAJ3,
                    2 => LUT_MUX2,
                    else => LUT_XOR3,
                };
                c.bles[b] = .{
                    .lut_mask = mask,
                    .in_src = .{
                        @intCast(b),
                        @intCast(4 + ((b * 2 + y) % 6)),
                        10, // north neighbor
                        12, // west neighbor
                    },
                    .use_carry = ((b & 1) == 1),
                    .use_ff = true,
                    .clk_domain = 1,
                    .carry_gen_mask = LUT_OR2,
                };
            }
            for (0..fabric.TRACKS) |t| {
                c.sb.out_mux[t] = @intCast((t + x) % 8);
                c.sb.dir_mask[t & 3] = 0x0F;
            }
            c.fanout_clb[0] = Fabric.clbIndex((x + 1) & 63, y);
            c.fanout_clb[1] = Fabric.clbIndex(x, (y + 1) & 63);
            c.fanout_clb[2] = Fabric.clbIndex((x + 1) & 63, (y + 1) & 63);
            c.fanout_count = 3;

            fab.state[idx].ff_q[1] = @truncate((x * 3 + y) & 1);
            fab.state[idx].ff_q[3] = @truncate((x ^ (y * 5)) & 1);
            wheel.push(1, .eval_clb, idx, 0);
        }
    }

    // 3. Cross-domain CRC/switchbox routing fabric (x = 36..55, y = 4..59)
    for (36..56) |x| {
        for (4..60) |y| {
            const idx = Fabric.clbIndex(x, y);
            const c = &fab.cfg[idx];
            c.active = true;
            const dom: u1 = @truncate((x + y) & 1);
            for (0..4) |b| {
                const mask: u16 = if (b == 0) LUT_INV0 else if (b == 1) LUT_XOR4 else LUT_MAJ3;
                c.bles[b] = .{
                    .lut_mask = mask,
                    .in_src = .{
                        @intCast((b + 3) & 3),
                        @intCast(4 + ((x + y + b) % 6)),
                        11, // south
                        13, // east
                    },
                    .use_carry = true,
                    .use_ff = (b != 2), // mix combinational + registered BLEs
                    .clk_domain = dom,
                    .carry_gen_mask = LUT_XOR2,
                };
            }
            for (0..fabric.TRACKS) |t| {
                c.sb.out_mux[t] = @intCast((t + y) % 8);
                c.sb.dir_mask[t & 3] = 0x0F;
            }
            c.fanout_clb[0] = Fabric.clbIndex((x + 63) & 63, y);
            c.fanout_clb[1] = Fabric.clbIndex(x, (y + 1) & 63);
            c.fanout_count = 2;

            fab.state[idx].ff_q[0] = @truncate((x + y * 7) & 1);
            wheel.push(2, .eval_clb, idx, 0);
        }
    }

    // 4. Initialize dual-port BRAMs with deterministic lookup tables and bind control CLBs
    for (0..fabric.NUM_BRAMS) |bi| {
        const br = &fab.brams[bi];
        for (0..fabric.BRAM_DEPTH) |a| {
            br.mem[a] = @truncate((a *% 0x9E37 +% bi *% 0x45D9) ^ (a >> 3));
        }
        const ctrl_a = Fabric.clbIndex(6 + (bi % 6), (bi * 4) & 63);
        const ctrl_b = Fabric.clbIndex(20 + (bi % 10), (10 + bi * 3) & 63);
        br.port_a = .{
            .clk_domain = 0,
            .addr = @intCast((bi * 17) & 1023),
            .din = 0,
            .dout = br.mem[0],
            .we = true,
            .en = true,
            .ctrl_clb = ctrl_a,
        };
        br.port_b = .{
            .clk_domain = 1,
            .addr = @intCast((bi * 31 + 5) & 1023),
            .din = 0,
            .dout = br.mem[1],
            .we = false,
            .en = true,
            .ctrl_clb = ctrl_b,
        };
    }

    // Schedule periodic clock edges on both domains:
    // clk_sys every 4 ticks, clk_io every 6 ticks, across 240 ticks (60 sys cycles, 40 io cycles).
    var t: u32 = 4;
    while (t <= 240) : (t += 4) {
        wheel.push(t, .clk_edge, 0, 0);
    }
    t = 6;
    while (t <= 240) : (t += 6) {
        wheel.push(t, .clk_edge, 1, 1);
    }
}

/// Feed CLB & BRAM outputs into BRAM ports and inject cross-domain stimulus each cycle.
pub fn driveBramPorts(fab: *Fabric, cycle: u32) void {
    for (0..fabric.NUM_BRAMS) |bi| {
        const br = &fab.brams[bi];
        const st_a = &fab.state[br.port_a.ctrl_clb];
        const st_b = &fab.state[br.port_b.ctrl_clb];

        var bits_a: u16 = 0;
        var bits_b: u16 = 0;
        for (0..4) |k| {
            bits_a |= (@as(u16, st_a.ff_q[k]) << @intCast(k));
            bits_a |= (@as(u16, st_a.carry_out[k]) << @intCast(k + 4));
            bits_b |= (@as(u16, st_b.ff_q[k]) << @intCast(k));
            bits_b |= (@as(u16, st_b.comb_out[k]) << @intCast(k + 4));
        }
        for (0..fabric.TRACKS) |tr| {
            bits_a |= (@as(u16, st_a.tracks_out[tr]) << @intCast(tr + 8));
            bits_b |= (@as(u16, st_b.tracks_out[tr]) << @intCast(tr + 8));
        }

        br.port_a.addr = @truncate((@as(u32, br.port_a.addr) + 1 + (bits_a & 0x1F)) & 1023);
        br.port_a.din = bits_a ^ @as(u16, @truncate(cycle *% 0x1337 +% bi));
        br.port_a.we = ((cycle + bi) & 1) == 0;

        br.port_b.addr = @truncate((@as(u32, br.port_b.addr) + 3 + (bits_b & 0x1F)) & 1023);
        br.port_b.din = bits_b ^ br.port_a.dout;
        br.port_b.we = ((cycle + bi) & 3) == 1;

        // Feed BRAM Port B dout back into control CLB's tracks_out to perturb LFSR/mesh
        const dout = br.port_b.dout;
        st_b.comb_out[0] ^= @truncate(dout & 1);
        st_b.comb_out[1] ^= @truncate((dout >> 4) & 1);
    }
}
