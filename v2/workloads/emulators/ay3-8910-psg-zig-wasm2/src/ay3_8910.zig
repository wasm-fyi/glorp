// Authentic AY-3-8910 logarithmic 16-step volume DAC (normalized for 3-channel mix into i16)
const DAC_TABLE = [16]u16{
    0, 68, 96, 136, 193, 273, 386, 546,
    772, 1092, 1545, 2185, 3091, 4373, 6186, 8750,
};

pub const Ay38910 = struct {
    regs: [16]u8 = @splat(0),

    // 3 tone channels
    tone_cnt: [3]u16 = @splat(0),
    tone_out: [3]u1 = @splat(0),

    // 17-bit noise LFSR
    noise_cnt: u16 = 0,
    noise_half: u1 = 0,
    noise_lfsr: u32 = 1,
    noise_out: u1 = 1,

    // Hardware envelope generator (16 shapes)
    env_cnt: u32 = 0,
    env_step: u8 = 0,
    env_vol: u4 = 0,
    env_holding: bool = false,
    env_attack: bool = false,

    pub fn reset(self: *Ay38910) void {
        self.* = .{};
    }

    pub fn writeReg(self: *Ay38910, reg: u8, val: u8) void {
        const r = reg & 0x0F;
        const masked: u8 = switch (r) {
            1, 3, 5 => val & 0x0F,
            6, 8, 9, 10 => val & 0x1F,
            13 => val & 0x0F,
            else => val,
        };
        self.regs[r] = masked;

        if (r == 13) {
            // Writing R13 resets envelope generator according to Continue/Attack/Alternate/Hold
            self.env_cnt = 0;
            self.env_step = 0;
            self.env_holding = false;
            self.env_attack = (masked & 0x04) != 0;
            self.env_vol = if (self.env_attack) 0 else 15;
        }
    }

    inline fn tonePeriod(self: *const Ay38910, ch: usize) u16 {
        const lo: u16 = self.regs[ch * 2];
        const hi: u16 = self.regs[ch * 2 + 1] & 0x0F;
        const p = (hi << 8) | lo;
        return if (p == 0) 1 else p;
    }

    inline fn noisePeriod(self: *const Ay38910) u16 {
        const p: u16 = self.regs[6] & 0x1F;
        return if (p == 0) 1 else p;
    }

    inline fn envPeriod(self: *const Ay38910) u32 {
        const p: u32 = @as(u32, self.regs[11]) | (@as(u32, self.regs[12]) << 8);
        return if (p == 0) 1 else p;
    }

    fn stepEnvelope(self: *Ay38910) void {
        if (self.env_holding) return;

        if (self.env_attack) {
            if (self.env_vol < 15) {
                self.env_vol +%= 1;
            } else {
                self.endEnvelopeCycle();
            }
        } else {
            if (self.env_vol > 0) {
                self.env_vol -%= 1;
            } else {
                self.endEnvelopeCycle();
            }
        }
    }

    fn endEnvelopeCycle(self: *Ay38910) void {
        const shape = self.regs[13] & 0x0F;
        const cont = (shape & 0x08) != 0;
        const alt = (shape & 0x02) != 0;
        const hold = (shape & 0x01) != 0;

        if (!cont) {
            // Continue == 0: hold at 0 after first cycle
            self.env_vol = 0;
            self.env_holding = true;
            return;
        }
        if (hold) {
            if (alt) {
                self.env_vol = if (self.env_attack) 0 else 15;
            } else {
                self.env_vol = if (self.env_attack) 15 else 0;
            }
            self.env_holding = true;
            return;
        }
        if (alt) {
            self.env_attack = !self.env_attack;
        } else {
            self.env_vol = if (self.env_attack) 0 else 15;
        }
    }

    /// Clocks the PSG by 1 internal prescaled tick (master_clock / 8).
    /// Returns mixed mono output sample across channels A, B, C.
    pub fn tick(self: *Ay38910) i32 {
        // 1. Update 3 tone counters
        var ch: usize = 0;
        while (ch < 3) : (ch += 1) {
            self.tone_cnt[ch] +%= 1;
            if (self.tone_cnt[ch] >= self.tonePeriod(ch)) {
                self.tone_cnt[ch] = 0;
                self.tone_out[ch] ^= 1;
            }
        }

        // 2. Update 17-bit noise LFSR (toggled every 2 * noise_period ticks)
        self.noise_cnt +%= 1;
        if (self.noise_cnt >= self.noisePeriod()) {
            self.noise_cnt = 0;
            self.noise_half ^= 1;
            if (self.noise_half == 0) {
                const bit0 = self.noise_lfsr & 1;
                const bit3 = (self.noise_lfsr >> 3) & 1;
                const fb = bit0 ^ bit3;
                self.noise_lfsr = (self.noise_lfsr >> 1) | (fb << 16);
                if (self.noise_lfsr == 0) self.noise_lfsr = 1;
                self.noise_out = @truncate(self.noise_lfsr);
            }
        }

        // 3. Update hardware envelope (clocked at 2 * env_period / 16 steps)
        self.env_cnt +%= 1;
        if (self.env_cnt >= self.envPeriod()) {
            self.env_cnt = 0;
            self.stepEnvelope();
        }

        // 4. Mix 3 channels: output = (tone | tone_dis) & (noise | noise_dis)
        const mixer = self.regs[7];
        var sum: i32 = 0;
        ch = 0;
        while (ch < 3) : (ch += 1) {
            const t_dis: u1 = @truncate((mixer >> @as(u3, @intCast(ch))) & 1);
            const n_dis: u1 = @truncate((mixer >> @as(u3, @intCast(ch + 3))) & 1);
            const active = (self.tone_out[ch] | t_dis) & (self.noise_out | n_dis);
            const vol_reg = self.regs[8 + ch];
            const lvl: u4 = if ((vol_reg & 0x10) != 0) self.env_vol else @truncate(vol_reg);
            if (active != 0) {
                sum += @as(i32, DAC_TABLE[lvl]);
            }
        }
        return sum;
    }
};
