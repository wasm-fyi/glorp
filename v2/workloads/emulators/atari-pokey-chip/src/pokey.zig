const std = @import("std");

/// Atari C012294 POKEY audio, timer, and polynomial-noise chip emulator.
/// Models 1.79 MHz master clock dividers (64 kHz / 15 kHz / 1.79 MHz),
/// Poly4/Poly5/Poly9/Poly17 LFSR counters, 16-bit paired timers (ch1+2, ch3+4),
/// high-pass D-flip-flops (ch1 clocked by ch3, ch2 clocked by ch4),
/// AUDC distortion & volume-only DAC mixing, and IRQST/RANDOM/POT registers.
pub const Pokey = struct {
    // Write registers
    audf: [4]u8 = .{ 0, 0, 0, 0 },
    audc: [4]u8 = .{ 0, 0, 0, 0 },
    audctl: u8 = 0,
    irqen: u8 = 0,
    skctl: u8 = 0x03,
    serout: u8 = 0,

    // Read status / I/O registers
    irqst: u8 = 0xFF,
    skstat: u8 = 0xFF,
    pot: [4]u8 = .{ 114, 148, 82, 200 },
    pot_counter: u8 = 0,
    allpot: u8 = 0xFF,

    // Polynomial shift registers (updated every 1.79 MHz cycle)
    poly4: u4 = 0xF,
    poly5: u5 = 0x1F,
    poly17: u17 = 0x1FFFF,

    // Base clock prescalers (from 1.7897725 MHz master clock)
    div64k: u8 = 28,
    div15k: u8 = 114,

    // Channel countdown timers and output flip-flops
    chan_counter: [4]u8 = .{ 1, 1, 1, 1 },
    chan_out: [4]u8 = .{ 0, 0, 0, 0 },
    hp_latch: [2]u8 = .{ 0, 0 },

    // Serial shift state and DC-blocking / low-pass downsampler
    ser_ticks: u16 = 0,
    dc_prev_in: f32 = 0.0,
    dc_prev_out: f32 = 0.0,
    lp_accum: f32 = 0.0,
    lp_count: u32 = 0,
    irq_edges: u32 = 0,
    total_cycles: u64 = 0,

    pub fn reset(self: *Pokey) void {
        self.* = .{};
        for (0..4) |i| {
            self.reloadChannel(i);
        }
    }

    pub fn writeReg(self: *Pokey, addr: u4, val: u8) void {
        switch (addr) {
            0x0 => self.audf[0] = val,
            0x1 => self.audc[0] = val,
            0x2 => self.audf[1] = val,
            0x3 => self.audc[1] = val,
            0x4 => self.audf[2] = val,
            0x5 => self.audc[2] = val,
            0x6 => self.audf[3] = val,
            0x7 => self.audc[3] = val,
            0x8 => self.audctl = val,
            0x9 => {
                // STIMER: reset channel counters and set initial flip-flops
                self.reloadChannel(0);
                self.reloadChannel(1);
                self.reloadChannel(2);
                self.reloadChannel(3);
                self.chan_out = .{ 0, 0, 0, 0 };
            },
            0xA => {
                // SKRES
                self.skstat |= 0xE0;
            },
            0xB => {
                // POTGO
                self.pot_counter = 0;
                self.allpot = 0x0F;
            },
            0xD => {
                self.serout = val;
                self.ser_ticks = 10;
            },
            0xE => {
                self.irqen = val;
                // Clearing bits in IRQEN resets corresponding latched bits in IRQST (active-low)
                self.irqst |= ~val;
            },
            0xF => {
                self.skctl = val;
                if ((val & 0x03) == 0) {
                    // Polynomial counters held in reset
                    self.poly4 = 0xF;
                    self.poly5 = 0x1F;
                    self.poly17 = 0x1FFFF;
                }
            },
            else => {},
        }
    }

    pub fn readReg(self: *const Pokey, addr: u4) u8 {
        return switch (addr) {
            0x0...0x3 => if (self.pot_counter > self.pot[addr]) self.pot[addr] else self.pot_counter,
            0x8 => self.allpot,
            0xA => blk: {
                // RANDOM: upper 8 bits of 17-bit (or 9-bit) poly register
                if ((self.skctl & 0x03) == 0) break :blk 0xFF;
                if ((self.audctl & 0x80) != 0) {
                    break :blk @truncate(self.poly17 >> 1);
                }
                break :blk @truncate(self.poly17 >> 9);
            },
            0xE => self.irqst,
            0xF => self.skstat,
            else => 0xFF,
        };
    }

    inline fn reloadChannel(self: *Pokey, ch: usize) void {
        const fast = (ch == 0 and (self.audctl & 0x40) != 0) or
            (ch == 2 and (self.audctl & 0x20) != 0);
        const joined_hi = (ch == 1 and (self.audctl & 0x10) != 0) or
            (ch == 3 and (self.audctl & 0x08) != 0);
        const base_delay: u16 = if (fast) (if (joined_hi) 7 else 4) else 1;
        _ = base_delay;
        self.chan_counter[ch] = self.audf[ch];
    }

    inline fn stepPolys(self: *Pokey) void {
        if ((self.skctl & 0x03) == 0) return;

        // 4-bit LFSR: x^4 + x^3 + 1 (inverted XNOR feedback for non-zero lock avoidance)
        const p4_fb: u4 = @intFromBool(((self.poly4 >> 3) ^ (self.poly4 >> 2)) & 1 == 0);
        self.poly4 = (self.poly4 << 1) | p4_fb;

        // 5-bit LFSR: x^5 + x^3 + 1
        const p5_fb: u5 = @intFromBool(((self.poly5 >> 4) ^ (self.poly5 >> 2)) & 1 == 0);
        self.poly5 = (self.poly5 << 1) | p5_fb;

        // 9-bit or 17-bit LFSR depending on AUDCTL bit 7
        if ((self.audctl & 0x80) != 0) {
            const p9_fb: u17 = @intFromBool(((self.poly17 >> 8) ^ (self.poly17 >> 3)) & 1 == 0);
            self.poly17 = ((self.poly17 << 1) | p9_fb) & 0x1FF;
        } else {
            const p17_fb: u17 = @intFromBool(((self.poly17 >> 16) ^ (self.poly17 >> 11)) & 1 == 0);
            self.poly17 = (self.poly17 << 1) | p17_fb;
        }
    }

    inline fn clockChannel(self: *Pokey, ch: usize) void {
        // AUDC bits 7..5 select distortion mode:
        // bit 7 = 0 -> gate with poly5
        // bit 6 = 1 -> pure tone (toggle output); else bit 5 = 1 -> poly4, bit 5 = 0 -> poly17/9
        const ctrl = self.audc[ch];
        const poly5_pass = ((ctrl & 0x80) != 0) or ((self.poly5 & 1) != 0);

        if (poly5_pass) {
            if ((ctrl & 0x40) != 0) {
                self.chan_out[ch] ^= 1;
            } else if ((ctrl & 0x20) != 0) {
                self.chan_out[ch] = @truncate(self.poly4 & 1);
            } else {
                self.chan_out[ch] = @truncate(self.poly17 & 1);
            }
        }

        // High-pass flip-flops:
        // Ch3 clocks HP latch for Ch1; Ch4 clocks HP latch for Ch2
        if (ch == 2) {
            self.hp_latch[0] = self.chan_out[0];
        } else if (ch == 3) {
            self.hp_latch[1] = self.chan_out[1];
        }

        // Timer IRQs for channels 1 (0x01), 2 (0x02), 4 (0x04)
        const irq_mask: u8 = switch (ch) {
            0 => 0x01,
            1 => 0x02,
            3 => 0x04,
            else => 0x00,
        };
        if (irq_mask != 0 and (self.irqen & irq_mask) != 0) {
            if ((self.irqst & irq_mask) != 0) {
                self.irqst &= ~irq_mask;
                self.irq_edges += 1;
            }
        }
    }

    inline fn decChannel(self: *Pokey, ch: usize) bool {
        if (self.chan_counter[ch] == 0) {
            self.chan_counter[ch] = self.audf[ch];
            return true;
        }
        self.chan_counter[ch] -= 1;
        return false;
    }

    /// Advance POKEY by `cycles` 1.79 MHz ticks and accumulate audio into `out_pcm`.
    /// Returns number of samples written to `out_pcm`.
    pub fn stepBlock(self: *Pokey, cycles: u32, cycles_per_sample: u32, out_pcm: []i16) usize {
        var sample_idx: usize = 0;
        const join12 = (self.audctl & 0x10) != 0;
        const join34 = (self.audctl & 0x08) != 0;
        const ch1_179 = (self.audctl & 0x40) != 0;
        const ch3_179 = (self.audctl & 0x20) != 0;
        const use_15k = (self.audctl & 0x01) != 0;

        var c: u32 = 0;
        while (c < cycles) : (c += 1) {
            self.total_cycles += 1;
            self.stepPolys();

            // Base clock pulse (64 kHz = /28 or 15 kHz = /114)
            var base_tick = false;
            if (use_15k) {
                self.div15k -= 1;
                if (self.div15k == 0) {
                    self.div15k = 114;
                    base_tick = true;
                }
            } else {
                self.div64k -= 1;
                if (self.div64k == 0) {
                    self.div64k = 28;
                    base_tick = true;
                }
            }

            if (base_tick and (self.skctl & 0x08) == 0) {
                if (self.pot_counter < 228) {
                    self.pot_counter += 1;
                    inline for (0..4) |p| {
                        if (self.pot_counter >= self.pot[p]) {
                            self.allpot &= ~(@as(u8, 1) << @intCast(p));
                        }
                    }
                }
            }

            // Channel 1 & 2 (optionally linked 16-bit)
            if (join12) {
                if (ch1_179 or base_tick) {
                    if (self.decChannel(0)) {
                        if (self.decChannel(1)) {
                            self.chan_counter[0] = self.audf[0];
                            self.chan_counter[1] = self.audf[1];
                            self.clockChannel(1);
                        }
                    }
                }
            } else {
                if (ch1_179 or base_tick) {
                    if (self.decChannel(0)) self.clockChannel(0);
                }
                if (base_tick) {
                    if (self.decChannel(1)) self.clockChannel(1);
                }
            }

            // Channel 3 & 4 (optionally linked 16-bit)
            if (join34) {
                if (ch3_179 or base_tick) {
                    if (self.decChannel(2)) {
                        if (self.decChannel(3)) {
                            self.chan_counter[2] = self.audf[2];
                            self.chan_counter[3] = self.audf[3];
                            self.clockChannel(3);
                        }
                    }
                }
            } else {
                if (ch3_179 or base_tick) {
                    if (self.decChannel(2)) self.clockChannel(2);
                }
                if (base_tick) {
                    if (self.decChannel(3)) self.clockChannel(3);
                }
            }

            // Compute 4-channel output with SIMD vector lane ops
            const out_bits = @Vector(4, i32){
                @as(i32, if ((self.audctl & 0x04) != 0) (self.chan_out[0] ^ self.hp_latch[0]) else self.chan_out[0]),
                @as(i32, if ((self.audctl & 0x02) != 0) (self.chan_out[1] ^ self.hp_latch[1]) else self.chan_out[1]),
                @as(i32, self.chan_out[2]),
                @as(i32, self.chan_out[3]),
            };
            const vol_only = @Vector(4, i32){
                @intFromBool((self.audc[0] & 0x10) != 0),
                @intFromBool((self.audc[1] & 0x10) != 0),
                @intFromBool((self.audc[2] & 0x10) != 0),
                @intFromBool((self.audc[3] & 0x10) != 0),
            };
            const vols = @Vector(4, i32){
                @as(i32, self.audc[0] & 0x0F),
                @as(i32, self.audc[1] & 0x0F),
                @as(i32, self.audc[2] & 0x0F),
                @as(i32, self.audc[3] & 0x0F),
            };
            const active = out_bits | vol_only;
            const ch_levels = active * vols;
            const sum_level: i32 = @reduce(.Add, ch_levels);

            // Non-linear POKEY DAC compression + DC-blocking filter
            const x = @as(f32, @floatFromInt(sum_level)) / 60.0;
            const compressed = x * (1.18 - 0.24 * x);
            const dc = compressed - self.dc_prev_in + 0.996 * self.dc_prev_out;
            self.dc_prev_in = compressed;
            self.dc_prev_out = dc;

            self.lp_accum += dc;
            self.lp_count += 1;

            if (self.lp_count >= cycles_per_sample) {
                const avg = self.lp_accum / @as(f32, @floatFromInt(self.lp_count));
                // Saturating float-to-int conversion via clamp & @intFromFloat
                const scaled = std.math.clamp(avg * 28000.0, -32767.0, 32767.0);
                if (sample_idx < out_pcm.len) {
                    out_pcm[sample_idx] = @intFromFloat(scaled);
                    sample_idx += 1;
                }
                self.lp_accum = 0.0;
                self.lp_count = 0;
            }
        }
        return sample_idx;
    }
};

/// Vectorized 4-sample SIMD audio frame energy + DC-corrected peak-to-peak accumulator.
pub fn analyzePcmSimd(samples: []const i16) u64 {
    var acc_sq: @Vector(4, i32) = @splat(0);
    var acc_diff: @Vector(4, i32) = @splat(0);
    var i: usize = 0;
    while (i + 4 <= samples.len) : (i += 4) {
        const v = @Vector(4, i32){
            @as(i32, samples[i]),
            @as(i32, samples[i + 1]),
            @as(i32, samples[i + 2]),
            @as(i32, samples[i + 3]),
        };
        const shifted = @Vector(4, i32){
            @as(i32, samples[i + 1]),
            @as(i32, samples[i + 2]),
            @as(i32, samples[i + 3]),
            @as(i32, if (i + 4 < samples.len) samples[i + 4] else samples[i + 3]),
        };
        acc_sq +%= (v >> @splat(4)) *% (v >> @splat(4));
        const d = v -% shifted;
        acc_diff +%= @select(i32, d < @as(@Vector(4, i32), @splat(0)), -d, d);
    }
    const e: u64 = @bitCast(@as(i64, @reduce(.Add, acc_sq)));
    const z: u64 = @bitCast(@as(i64, @reduce(.Add, acc_diff)));
    return (e *% 0x9E3779B97F4A7C15) ^ z;
}
