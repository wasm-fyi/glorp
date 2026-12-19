const std = @import("std");

pub const GRID_W: usize = 64;
pub const GRID_H: usize = 64;
pub const NUM_CLBS: usize = GRID_W * GRID_H; // 4096 CLBs
pub const BLES_PER_CLB: usize = 4; // 16,384 4-LUTs + DFFs
pub const TRACKS: usize = 6; // 6 routing tracks per switchbox edge
pub const NUM_BRAMS: usize = 16; // 16 dual-port 1024 x 16-bit BRAM blocks
pub const BRAM_DEPTH: usize = 1024;

/// A single Basic Logic Element (BLE): 4-input LUT + carry chain + DFF.
pub const BleConfig = struct {
    /// 16-bit truth table indexed by (i3<<3)|(i2<<2)|(i1<<1)|i0.
    lut_mask: u16,
    /// Input pin sources: bits [0..2]=track/local source, bits [3..5]=pin sel.
    /// Encoding:
    ///   0..3   : local BLE feedback within same CLB (BLE 0..3 q/comb)
    ///   4..9   : switchbox incoming tracks 0..5
    ///   10..13 : neighbor CLB direct outputs (N, S, W, E)
    ///   14     : constant 0
    ///   15     : constant 1
    in_src: [4]u8,
    use_carry: bool,
    use_ff: bool,
    /// Clock domain: 0 = clk_sys, 1 = clk_io
    clk_domain: u1,
    /// Carry-chain propagate/generate mode:
    ///   carry_out = (lut_out & carry_in) | (gen_bit & ~lut_out)
    ///   sum_out   = lut_out ^ carry_in
    carry_gen_mask: u16,
};

/// Switchbox routing configuration for a CLB tile (Wilton-like 6-track mux).
/// Each outgoing track t in 0..TRACKS selects one of 8 sources:
///   0..3: local BLE 0..3 outputs
///   4..7: incoming tracks from (N, S, W, E) on twisted track indices
pub const SwitchboxConfig = struct {
    out_mux: [TRACKS]u8, // 6 outgoing track mux selects (4 directions packed or uniform)
    dir_mask: [4]u8,     // bitmask of active driven directions (N=1,S=2,W=4,E=8)
};

pub const ClbConfig = struct {
    bles: [BLES_PER_CLB]BleConfig,
    sb: SwitchboxConfig,
    active: bool,
    /// Fanout targets (up to 4 downstream CLB indices for event-driven propagation)
    fanout_clb: [4]u16,
    fanout_count: u8,
};

pub const ClbState = struct {
    comb_out: [BLES_PER_CLB]u1,
    ff_q: [BLES_PER_CLB]u1,
    carry_out: [BLES_PER_CLB]u1,
    /// Outgoing switchbox track values driven by this CLB
    tracks_out: [TRACKS]u1,
    /// Incoming switchbox track values latched from neighbors
    tracks_in: [TRACKS]u1,
};

pub const BramPort = struct {
    clk_domain: u1,
    addr: u10,
    din: u16,
    dout: u16,
    we: bool,
    en: bool,
    /// Mapped CLB coordinates driving addr[9:0], din[15:0], we, and receiving dout
    ctrl_clb: u16,
};

pub const BramBlock = struct {
    mem: [BRAM_DEPTH]u16,
    port_a: BramPort,
    port_b: BramPort,
};

pub const FabricStats = struct {
    lut_evals: u64 = 0,
    carry_props: u64 = 0,
    sb_routes: u64 = 0,
    ff_captures: u64 = 0,
    bram_reads: u64 = 0,
    bram_writes: u64 = 0,
};

pub const Fabric = struct {
    cfg: [NUM_CLBS]ClbConfig,
    state: [NUM_CLBS]ClbState,
    brams: [NUM_BRAMS]BramBlock,
    stats: FabricStats,

    pub fn reset(self: *Fabric) void {
        @memset(std.mem.asBytes(&self.cfg), 0);
        @memset(std.mem.asBytes(&self.state), 0);
        @memset(std.mem.asBytes(&self.brams), 0);
        self.stats = .{};
    }

    pub inline fn clbIndex(x: usize, y: usize) u16 {
        return @intCast((y & (GRID_H - 1)) * GRID_W + (x & (GRID_W - 1)));
    }

    /// Evaluate a single CLB: all 4 BLEs including fast carry chain and switchbox muxes.
    /// Returns true if any combinational output or switchbox outgoing track changed.
    pub fn evalClbComb(self: *Fabric, idx: u16) bool {
        const c = &self.cfg[idx];
        if (!c.active) return false;
        const st = &self.state[idx];

        const x: usize = idx % GRID_W;
        const y: usize = idx / GRID_W;
        const n_idx = clbIndex(x, (y + GRID_H - 1) & (GRID_H - 1));
        const s_idx = clbIndex(x, (y + 1) & (GRID_H - 1));
        const w_idx = clbIndex((x + GRID_W - 1) & (GRID_W - 1), y);
        const e_idx = clbIndex((x + 1) & (GRID_W - 1), y);

        // Gather incoming switchbox tracks from N, S, W, E with Wilton twist
        inline for (0..TRACKS) |t| {
            const src_dir = (t + idx) & 3;
            const nb_idx = switch (src_dir) {
                0 => n_idx,
                1 => s_idx,
                2 => w_idx,
                else => e_idx,
            };
            const twist_t = (t + 1) % TRACKS;
            st.tracks_in[t] = self.state[nb_idx].tracks_out[twist_t];
        }

        // Carry-in enters from south neighbor's BLE[3] carry_out
        var carry: u1 = self.state[s_idx].carry_out[3];
        var changed = false;

        for (0..BLES_PER_CLB) |b| {
            const ble = &c.bles[b];
            var addr: u4 = 0;
            inline for (0..4) |p| {
                const src = ble.in_src[p];
                const bit: u1 = switch (src) {
                    0...3 => blk: {
                        const lb = src;
                        break :blk if (c.bles[lb].use_ff) st.ff_q[lb] else st.comb_out[lb];
                    },
                    4...9 => st.tracks_in[src - 4],
                    10 => self.state[n_idx].comb_out[b],
                    11 => self.state[s_idx].comb_out[b],
                    12 => self.state[w_idx].comb_out[b],
                    13 => self.state[e_idx].comb_out[b],
                    14 => 0,
                    else => 1,
                };
                addr |= (@as(u4, bit) << @intCast(p));
            }

            const lut_val: u1 = @truncate((ble.lut_mask >> addr) & 1);
            self.stats.lut_evals += 1;

            var out_bit: u1 = lut_val;
            var next_carry: u1 = carry;
            if (ble.use_carry) {
                const gen_val: u1 = @truncate((ble.carry_gen_mask >> addr) & 1);
                out_bit = lut_val ^ carry;
                next_carry = (lut_val & carry) | ((~lut_val) & gen_val);
                self.stats.carry_props += 1;
            }

            if (st.comb_out[b] != out_bit or st.carry_out[b] != next_carry) {
                changed = true;
            }
            st.comb_out[b] = out_bit;
            st.carry_out[b] = next_carry;
            carry = next_carry;
        }

        // Update outgoing switchbox tracks
        for (0..TRACKS) |t| {
            const sel = c.sb.out_mux[t];
            const val: u1 = if (sel < 4)
                (if (c.bles[sel].use_ff) st.ff_q[sel] else st.comb_out[sel])
            else
                st.tracks_in[(sel - 4) % TRACKS];
            if (st.tracks_out[t] != val) {
                st.tracks_out[t] = val;
                changed = true;
            }
            self.stats.sb_routes += 1;
        }

        return changed;
    }

    /// Capture registered DFFs for a given clock domain (0 or 1).
    pub fn clockDomainEdge(self: *Fabric, domain: u1, changed_clbs: []u16) usize {
        var count: usize = 0;
        for (0..NUM_CLBS) |i| {
            const c = &self.cfg[i];
            if (!c.active) continue;
            const st = &self.state[i];
            var latched = false;
            for (0..BLES_PER_CLB) |b| {
                const ble = &c.bles[b];
                if (ble.use_ff and ble.clk_domain == domain) {
                    if (st.ff_q[b] != st.comb_out[b]) {
                        st.ff_q[b] = st.comb_out[b];
                        latched = true;
                    }
                    self.stats.ff_captures += 1;
                }
            }
            if (latched and count < changed_clbs.len) {
                changed_clbs[count] = @intCast(i);
                count += 1;
            }
        }

        // Synchronous dual-port BRAM operations on this clock domain
        for (0..NUM_BRAMS) |bi| {
            const br = &self.brams[bi];
            if (br.port_a.en and br.port_a.clk_domain == domain) {
                if (br.port_a.we) {
                    br.mem[br.port_a.addr] = br.port_a.din;
                    self.stats.bram_writes += 1;
                }
                br.port_a.dout = br.mem[br.port_a.addr];
                self.stats.bram_reads += 1;
            }
            if (br.port_b.en and br.port_b.clk_domain == domain) {
                if (br.port_b.we) {
                    // Port B collision resolves deterministically after Port A
                    br.mem[br.port_b.addr] = br.port_b.din;
                    self.stats.bram_writes += 1;
                }
                br.port_b.dout = br.mem[br.port_b.addr];
                self.stats.bram_reads += 1;
            }
        }

        return count;
    }
};
