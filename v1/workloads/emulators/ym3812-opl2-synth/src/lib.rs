#![no_std]

mod opl2;
mod tables;

use core::panic::PanicInfo;
use opl2::Ym3812;
use tables::SLOT_TO_REG;
use xxhash_rust::xxh64::xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

static mut CHIP: Ym3812 = Ym3812::new();
static mut PCM_BUF: [u8; 4096] = [0u8; 4096];

#[derive(Copy, Clone)]
struct Patch {
    mod_20: u8,
    mod_40: u8,
    mod_60: u8,
    mod_80: u8,
    mod_e0: u8,
    car_20: u8,
    car_40: u8,
    car_60: u8,
    car_80: u8,
    car_e0: u8,
    ch_c0: u8,
}

// Classic AdLib FM & Additive patches exercising all 4 OPL2 waveforms, KSL, and FB
const PATCHES: [Patch; 6] = [
    // 0: AdLib FM Brass (waveform 0 + 1, KSL=1, FB=5)
    Patch {
        mod_20: 0x21, mod_40: 0x4F, mod_60: 0xF2, mod_80: 0x54, mod_e0: 0x00,
        car_20: 0x21, car_40: 0x04, car_60: 0xD2, car_80: 0x46, car_e0: 0x01,
        ch_c0: 0x0A,
    },
    // 1: FM Slap Bass (waveform 2 + 0, KSL=2, FB=6)
    Patch {
        mod_20: 0x02, mod_40: 0x98, mod_60: 0xF5, mod_80: 0x27, mod_e0: 0x02,
        car_20: 0x21, car_40: 0x02, car_60: 0xF3, car_80: 0x37, car_e0: 0x00,
        ch_c0: 0x0C,
    },
    // 2: Additive Organ (CNT=1, waveform 3 + 0, vibrato + tremolo)
    Patch {
        mod_20: 0xE2, mod_40: 0x10, mod_60: 0xF1, mod_80: 0x25, mod_e0: 0x03,
        car_20: 0xE1, car_40: 0x06, car_60: 0xF1, car_80: 0x25, car_e0: 0x00,
        ch_c0: 0x05,
    },
    // 3: FM Harp / Bell (waveform 1 + 2, FB=3)
    Patch {
        mod_20: 0x04, mod_40: 0x52, mod_60: 0xF6, mod_80: 0x38, mod_e0: 0x01,
        car_20: 0x21, car_40: 0x08, car_60: 0xE4, car_80: 0x48, car_e0: 0x02,
        ch_c0: 0x06,
    },
    // 4: Additive Choir Pad (CNT=1, AM+VIB, waveform 0 + 3)
    Patch {
        mod_20: 0xE1, mod_40: 0x4C, mod_60: 0x82, mod_80: 0x24, mod_e0: 0x00,
        car_20: 0xE2, car_40: 0x0A, car_60: 0x92, car_80: 0x24, car_e0: 0x03,
        ch_c0: 0x03,
    },
    // 5: FM Lead Synth (waveform 3 + 2, FB=7)
    Patch {
        mod_20: 0x41, mod_40: 0x8E, mod_60: 0xF3, mod_80: 0x36, mod_e0: 0x03,
        car_20: 0x61, car_40: 0x03, car_60: 0xF2, car_80: 0x36, car_e0: 0x02,
        ch_c0: 0x0E,
    },
];

const FNUM_TABLE: [u16; 12] = [345, 365, 387, 410, 435, 460, 488, 517, 547, 580, 615, 651];

fn load_patch(chip: &mut Ym3812, ch: usize, p: &Patch) {
    let rm = SLOT_TO_REG[ch * 2];
    let rc = SLOT_TO_REG[ch * 2 + 1];
    chip.write_reg(0x20 + rm, p.mod_20);
    chip.write_reg(0x40 + rm, p.mod_40);
    chip.write_reg(0x60 + rm, p.mod_60);
    chip.write_reg(0x80 + rm, p.mod_80);
    chip.write_reg(0xE0 + rm, p.mod_e0);

    chip.write_reg(0x20 + rc, p.car_20);
    chip.write_reg(0x40 + rc, p.car_40);
    chip.write_reg(0x60 + rc, p.car_60);
    chip.write_reg(0x80 + rc, p.car_80);
    chip.write_reg(0xE0 + rc, p.car_e0);

    chip.write_reg(0xC0 + (ch as u8), p.ch_c0);
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let chip = unsafe { &mut *core::ptr::addr_of_mut!(CHIP) };
    let buf = unsafe { &mut *core::ptr::addr_of_mut!(PCM_BUF) };
    chip.reset();

    // Enable waveform select + note-select
    chip.write_reg(0x01, 0x20);
    chip.write_reg(0x08, 0x40);

    // Configure melody channels 0..5
    for ch in 0..6 {
        load_patch(chip, ch, &PATCHES[ch]);
    }

    // Configure percussion channels 6..8 (BD, HH/SD, TOM/CYM)
    load_patch(chip, 6, &PATCHES[1]);
    load_patch(chip, 7, &PATCHES[3]);
    load_patch(chip, 8, &PATCHES[5]);
    chip.write_reg(0xA6, 0x57);
    chip.write_reg(0xB6, 0x04);
    chip.write_reg(0xA7, 0x20);
    chip.write_reg(0xB7, 0x10);
    chip.write_reg(0xA8, 0x40);
    chip.write_reg(0xB8, 0x0C);

    let mut digest: u64 = 0x9E37_79B9_7F4A_7C15;
    let mut energy_acc: u64 = 0;
    let mut zero_crossings: u64 = 0;
    let mut prev_sample: i16 = 0;

    // Step through 16 musical patterns: first 12 in rhythm mode, last 4 in 9-channel FM/additive mode
    for step in 0..16usize {
        for ch in 0..6 {
            let note = (step * 5 + ch * 3) % 12;
            let block = ((step + ch) % 4 + 2) as u8;
            let fnum = FNUM_TABLE[note];
            chip.write_reg(0xA0 + ch as u8, (fnum & 0xFF) as u8);
            // Key off then key on on even steps to exercise attack/release envelopes
            if (step & 1) == 0 {
                chip.write_reg(0xB0 + ch as u8, (block << 2) | ((fnum >> 8) as u8 & 3));
            }
            chip.write_reg(0xB0 + ch as u8, 0x20 | (block << 2) | ((fnum >> 8) as u8 & 3));
        }

        if step < 12 {
            // Rhythm mode with AM & VIB depth toggled across steps
            let depth = if (step & 2) != 0 { 0xC0 } else { 0x00 };
            let trig = match step & 3 {
                0 => 0x10 | 0x01,       // BD + HH
                1 => 0x08 | 0x01,       // SD + HH
                2 => 0x10 | 0x04 | 0x02,// BD + TOM + CYM
                _ => 0x08 | 0x02,       // SD + CYM
            };
            chip.write_reg(0xBD, depth | 0x20 | trig);
        } else {
            // Switch to 9-channel melodic mode for ch6..ch8
            chip.write_reg(0xBD, 0x00);
            for ch in 6..9 {
                let fnum = FNUM_TABLE[(step + ch) % 12];
                chip.write_reg(0xA0 + ch as u8, (fnum & 0xFF) as u8);
                chip.write_reg(0xB0 + ch as u8, 0x20 | (3 << 2) | ((fnum >> 8) as u8 & 3));
            }
        }

        // Render 256 samples (512 bytes) per step -> 4096 bytes total per pass, 2 passes = 8192 samples
        for s in 0..512usize {
            let sample = chip.step_sample();
            let le = sample.to_le_bytes();
            let off = ((step * 512 + s) * 2) & 4095;
            buf[off] = le[0];
            buf[off + 1] = le[1];
            energy_acc = energy_acc.wrapping_add((sample as i64).unsigned_abs());
            if (prev_sample < 0 && sample >= 0) || (prev_sample >= 0 && sample < 0) {
                zero_crossings += 1;
            }
            prev_sample = sample;

            if off + 2 == 4096 {
                digest = xxh64(buf, digest);
            }
        }
    }

    digest ^ energy_acc.wrapping_mul(0xBF58_476D_1CE4_E5B9) ^ zero_crossings
}
