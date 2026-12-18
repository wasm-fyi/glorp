pub const Timer0 = struct {
    tccr0a: u8 = 0,
    tccr0b: u8 = 0,
    tcnt0: u8 = 0,
    ocr0a: u8 = 0,
    ocr0b: u8 = 0,
    timsk0: u8 = 0,
    tifr0: u8 = 0,
    prescale_cnt: u16 = 0,
    phase_down: bool = false,
    oc0a_pin: bool = false,
    oc0b_pin: bool = false,
    pwm_high_ticks: u32 = 0,

    pub fn reset(self: *Timer0) void {
        self.* = .{};
    }

    fn prescaleDivisor(cs: u8) u16 {
        return switch (cs & 0x07) {
            1 => 1,
            2 => 8,
            3 => 64,
            4 => 256,
            5 => 1024,
            else => 0,
        };
    }

    fn applyCompareAction(com_mode: u8, pin: *bool, is_bottom_or_ovf: bool, is_match: bool, down: bool) void {
        switch (com_mode & 0x03) {
            1 => {
                if (is_match) pin.* = !pin.*;
            },
            2 => {
                // Non-inverting PWM: clear on match (up), set at BOTTOM (or match down)
                if (is_bottom_or_ovf) {
                    pin.* = true;
                } else if (is_match) {
                    pin.* = down;
                }
            },
            3 => {
                // Inverting PWM: set on match (up), clear at BOTTOM
                if (is_bottom_or_ovf) {
                    pin.* = false;
                } else if (is_match) {
                    pin.* = !down;
                }
            },
            else => {},
        }
    }

    pub fn tick(self: *Timer0, cpu_cycles: u32) void {
        const div = prescaleDivisor(self.tccr0b);
        if (div == 0) return;

        const wgm: u8 = ((self.tccr0b & 0x08) >> 1) | (self.tccr0a & 0x03);
        const com0a: u8 = (self.tccr0a >> 6) & 0x03;
        const com0b: u8 = (self.tccr0a >> 4) & 0x03;

        var c: u32 = 0;
        while (c < cpu_cycles) : (c += 1) {
            self.prescale_cnt +%= 1;
            if (self.prescale_cnt < div) continue;
            self.prescale_cnt = 0;

            const top: u8 = if (wgm == 2 or wgm == 5 or wgm == 7) self.ocr0a else 0xFF;

            if (wgm == 1 or wgm == 5) {
                // Phase-correct PWM
                if (!self.phase_down) {
                    if (self.tcnt0 >= top) {
                        self.phase_down = true;
                        if (self.tcnt0 > 0) self.tcnt0 -%= 1;
                    } else {
                        self.tcnt0 +%= 1;
                    }
                } else {
                    if (self.tcnt0 == 0) {
                        self.phase_down = false;
                        self.tifr0 |= 0x01; // TOV0 at BOTTOM
                        self.tcnt0 +%= 1;
                    } else {
                        self.tcnt0 -%= 1;
                    }
                }
                if (self.tcnt0 == self.ocr0a) {
                    self.tifr0 |= 0x02; // OCF0A
                    applyCompareAction(com0a, &self.oc0a_pin, false, true, self.phase_down);
                }
                if (self.tcnt0 == self.ocr0b) {
                    self.tifr0 |= 0x04; // OCF0B
                    applyCompareAction(com0b, &self.oc0b_pin, false, true, self.phase_down);
                }
            } else {
                // Normal (0), CTC (2), or Fast PWM (3, 7)
                const next_val: u8 = if (self.tcnt0 == top) 0 else self.tcnt0 +% 1;
                const wrapped = (self.tcnt0 == top);
                self.tcnt0 = next_val;

                if (wrapped) {
                    if (wgm == 0 or wgm == 3 or wgm == 7) {
                        self.tifr0 |= 0x01; // TOV0
                    }
                    if (wgm == 3 or wgm == 7) {
                        applyCompareAction(com0a, &self.oc0a_pin, true, false, false);
                        applyCompareAction(com0b, &self.oc0b_pin, true, false, false);
                    }
                }
                if (self.tcnt0 == self.ocr0a) {
                    self.tifr0 |= 0x02; // OCF0A
                    applyCompareAction(com0a, &self.oc0a_pin, false, true, false);
                }
                if (self.tcnt0 == self.ocr0b) {
                    self.tifr0 |= 0x04; // OCF0B
                    applyCompareAction(com0b, &self.oc0b_pin, false, true, false);
                }
            }

            if (self.oc0a_pin) self.pwm_high_ticks +%= 1;
        }
    }

    pub fn pendingInterruptVector(self: *Timer0) ?u16 {
        // Priority: COMPA (0x001C) > COMPB (0x001E) > OVF (0x0020)
        if ((self.timsk0 & 0x02) != 0 and (self.tifr0 & 0x02) != 0) {
            self.tifr0 &= ~@as(u8, 0x02);
            return 0x001C;
        }
        if ((self.timsk0 & 0x04) != 0 and (self.tifr0 & 0x04) != 0) {
            self.tifr0 &= ~@as(u8, 0x04);
            return 0x001E;
        }
        if ((self.timsk0 & 0x01) != 0 and (self.tifr0 & 0x01) != 0) {
            self.tifr0 &= ~@as(u8, 0x01);
            return 0x0020;
        }
        return null;
    }
};
