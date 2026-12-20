const Ay38910 = @import("ay3_8910.zig").Ay38910;

// PAL ZX Spectrum / MSX style chiptune note periods (1.7734 MHz / (16 * freq))
const BASS_PERIODS = [_]u16{ 426, 426, 380, 358, 319, 319, 284, 253 };
const LEAD_ARPS = [_]u16{ 213, 179, 142, 106, 190, 159, 127, 95 };

pub fn applyTrackFrame(psg: *Ay38910, frame: usize) void {
    const step = frame & 31;
    const bass_p = BASS_PERIODS[(frame >> 2) & 7];
    const lead_p = LEAD_ARPS[(frame + (frame >> 3)) & 7];
    const chord_p: u16 = lead_p + (lead_p >> 1);

    // Channel A: Lead square wave with periodic vibrato
    const vib: u16 = if ((frame & 1) == 0) 0 else 2;
    const pa = lead_p + vib;
    psg.writeReg(0, @truncate(pa));
    psg.writeReg(1, @truncate(pa >> 8));

    // Channel B: Harmony chord / hardware envelope sweep
    psg.writeReg(2, @truncate(chord_p));
    psg.writeReg(3, @truncate(chord_p >> 8));

    // Channel C: Driving bassline + envelope
    psg.writeReg(4, @truncate(bass_p));
    psg.writeReg(5, @truncate(bass_p >> 8));

    // Noise period varies on percussion hits
    const is_snare = (step & 7) == 4;
    const is_hat = (step & 3) == 2;
    psg.writeReg(6, if (is_snare) 18 else if (is_hat) 5 else 12);

    // Mixer R7 (active low: bits 0..2 tone, bits 3..5 noise)
    var r7: u8 = 0b00_111_000; // all 3 tones on, all noise off
    if (is_snare) {
        r7 = 0b00_101_001; // Channel B noise on, Channel A tone muted briefly
    } else if (is_hat) {
        r7 = 0b00_011_000; // Channel C mixes tone + crisp hi-hat noise
    }
    psg.writeReg(7, r7);

    // Volumes & Envelope mode
    psg.writeReg(8, if (is_snare) 13 else 14);
    psg.writeReg(9, 0x10); // Channel B uses hardware envelope!
    psg.writeReg(10, if ((step & 1) == 0) 0x10 else 12); // Channel C alternates env & fixed vol

    // Update envelope period & cycle through all 16 hardware envelope shapes!
    if ((frame & 3) == 0) {
        const env_p: u16 = 38 + @as(u16, @intCast((frame * 7) & 0x3F));
        psg.writeReg(11, @truncate(env_p));
        psg.writeReg(12, @truncate(env_p >> 8));
        psg.writeReg(13, @truncate((frame >> 2) & 0x0F));
    }
}
