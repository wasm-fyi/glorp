mod chip;
mod operator;
mod tables;

use chip::Opl3Chip;
use tables::eval_opl3_waveform;
use xxhash_rust::xxh3::xxh3_64;

static mut OPL3: Opl3Chip = Opl3Chip::new();

fn slot_reg_offset(op_in_bank: usize) -> u16 {
    let group = op_in_bank / 6;
    let idx = op_in_bank % 6;
    (group * 8 + idx) as u16
}

fn setup_2op_patch(chip: &mut Opl3Chip, ch: usize, mod_ws: u8, car_ws: u8, fb: u8, pan: u8) {
    let bank = (ch / 9) as u16 * 0x100;
    let local = ch % 9;
    let m_op = (local / 3) * 6 + (local % 3);
    let c_op = m_op + 3;
    let m_off = slot_reg_offset(m_op);
    let c_off = slot_reg_offset(c_op);

    // Modulator
    chip.write_reg(bank + 0x20 + m_off, 0x21); // EGT=1, MULT=1
    chip.write_reg(bank + 0x40 + m_off, 0x14); // TL=20
    chip.write_reg(bank + 0x60 + m_off, 0xF4); // AR=15, DR=4
    chip.write_reg(bank + 0x80 + m_off, 0x46); // SL=4, RR=6
    chip.write_reg(bank + 0xE0 + m_off, mod_ws);

    // Carrier
    chip.write_reg(bank + 0x20 + c_off, 0xE1); // AM=1, VIB=1, EGT=1, MULT=1
    chip.write_reg(bank + 0x40 + c_off, 0x00); // TL=0
    chip.write_reg(bank + 0x60 + c_off, 0xE5); // AR=14, DR=5
    chip.write_reg(bank + 0x80 + c_off, 0x27); // SL=2, RR=7
    chip.write_reg(bank + 0xE0 + c_off, car_ws);

    // Pan + Feedback + FM
    chip.write_reg(bank + 0xC0 + (local as u16), ((pan & 0x0F) << 4) | ((fb & 7) << 1));
}

fn run_kats(chip: &mut Opl3Chip) -> Result<(), u64> {
    // KAT 1: Verify all 8 OPL3 waveforms yield distinct non-zero signatures
    let mut sigs = [0i64; 8];
    for ws in 0..8u8 {
        let mut acc = 0i64;
        for p in (0..1024u32).step_by(17) {
            let s = eval_opl3_waveform(ws, p, 0) as i64;
            acc = acc.wrapping_mul(31).wrapping_add(s);
        }
        sigs[ws as usize] = acc;
    }
    for i in 0..8 {
        for j in (i + 1)..8 {
            if sigs[i] == sigs[j] {
                return Err(0xDEAD_0001);
            }
        }
    }

    // KAT 2: 4-channel stereo routing isolation (CHA only vs CHC only)
    chip.reset();
    chip.write_reg(0x105, 0x01); // OPL3 mode on
    setup_2op_patch(chip, 0, 0, 0, 3, 0x01); // CHA only
    chip.write_reg(0xA0, 0x81);
    chip.write_reg(0xB0, 0x31); // Key-on, block=4, fnum=0x181
    let mut ch_a_energy = 0i64;
    let mut ch_b_energy = 0i64;
    for _ in 0..64 {
        let f = chip.step_frame();
        ch_a_energy += (f[0] as i64).abs();
        ch_b_energy += (f[1] as i64).abs();
    }
    if ch_a_energy == 0 || ch_b_energy != 0 {
        return Err(0xDEAD_0002);
    }

    Ok(())
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let chip = unsafe { &mut *(&raw mut OPL3) };
    if let Err(code) = run_kats(chip) {
        return code;
    }

    chip.reset();
    chip.write_reg(0x105, 0x01); // Enable OPL3
    chip.write_reg(0x104, 0x0B); // Enable 4-op pairs 0 (ch 0+3), 1 (ch 1+4), 3 (ch 9+12)

    // Configure 4-op brass/organ patches on ch 0+3 and ch 1+4, plus 4-op bass on ch 9+12
    setup_2op_patch(chip, 0, 0, 4, 5, 0x05); // CHA + CHC
    setup_2op_patch(chip, 3, 2, 1, 2, 0x05);
    setup_2op_patch(chip, 1, 3, 6, 4, 0x0A); // CHB + CHD
    setup_2op_patch(chip, 4, 5, 0, 1, 0x0A);
    setup_2op_patch(chip, 9, 7, 2, 6, 0x0F); // All 4 stereo channels
    setup_2op_patch(chip, 12, 1, 4, 0, 0x0F);

    // Remaining 2-op melodic + percussion channels across all 8 waveforms
    for ch in [2usize, 5, 6, 7, 8, 10, 11, 13, 14, 15, 16, 17] {
        let ws_m = (ch % 8) as u8;
        let ws_c = ((ch * 3 + 1) % 8) as u8;
        let pan = (1u8 << (ch % 4)) | (1u8 << ((ch + 1) % 4));
        setup_2op_patch(chip, ch, ws_m, ws_c, (ch & 7) as u8, pan);
    }

    const NOTES: [u16; 12] = [0x157, 0x16B, 0x181, 0x198, 0x1B0, 0x1CA, 0x1E5, 0x202, 0x220, 0x241, 0x263, 0x287];
    let mut pcm_buf = [0u8; 512];
    let mut buf_pos = 0usize;
    let mut digest = 0xCBF2_9CE4_8422_2325u64;

    for tick in 0..4096u32 {
        // Sequencer updates every 128 samples
        if (tick & 127) == 0 {
            let step = (tick >> 7) as usize;
            let n0 = NOTES[(step * 3) % 12];
            let n1 = NOTES[(step * 5 + 4) % 12];
            let n2 = NOTES[(step * 7 + 7) % 12];

            // Key-off then Key-on primary 4-op & 2-op voices with rotating OPL3 panning
            let ch_a = (step % 3) as u16;
            chip.write_reg(0xB0 + ch_a, 0x10);
            chip.write_reg(0xA0 + ch_a, (n0 & 0xFF) as u8);
            chip.write_reg(0xB0 + ch_a, 0x20 | (((step & 3) as u8 + 3) << 2) | ((n0 >> 8) as u8));

            let ch_b = 9 + (step % 3) as u16;
            chip.write_reg(0x100 + 0xB0 + (ch_b - 9), 0x10);
            chip.write_reg(0x100 + 0xA0 + (ch_b - 9), (n1 & 0xFF) as u8);
            chip.write_reg(0x100 + 0xB0 + (ch_b - 9), 0x20 | (3 << 2) | ((n1 >> 8) as u8));

            // 2-op arpeggio across banks 0 and 1
            let arp_ch = 6 + (step % 3) as u16;
            chip.write_reg(0xB0 + arp_ch, 0x00);
            chip.write_reg(0xA0 + arp_ch, (n2 & 0xFF) as u8);
            chip.write_reg(0xB0 + arp_ch, 0x20 | (5 << 2) | ((n2 >> 8) as u8));

            let arp2 = 13 + (step % 5) as u16;
            chip.write_reg(0x100 + 0xB0 + (arp2 - 9), 0x00);
            chip.write_reg(0x100 + 0xA0 + (arp2 - 9), ((n2 + 12) & 0xFF) as u8);
            chip.write_reg(0x100 + 0xB0 + (arp2 - 9), 0x20 | (4 << 2) | (((n2 + 12) >> 8) as u8));
        }

        let frame = chip.step_frame();
        for c in 0..4 {
            let bytes = (frame[c] as i16).to_le_bytes();
            pcm_buf[buf_pos] = bytes[0];
            pcm_buf[buf_pos + 1] = bytes[1];
            buf_pos += 2;
        }
        if buf_pos >= pcm_buf.len() {
            digest ^= xxh3_64(&pcm_buf);
            digest = digest.rotate_left(11).wrapping_mul(0x100000001b3);
            buf_pos = 0;
        }
    }

    digest
}
