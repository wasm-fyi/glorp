#![no_std]

mod bitstream;
mod exp_golomb;

use bitstream::{BitReader, BitWriter};
use core::panic::PanicInfo;
use exp_golomb::{
    read_me_cbp, read_se, read_te, read_ue, write_me_cbp, write_se, write_te, write_ue,
};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

#[inline(always)]
fn fnv1a_u64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h.wrapping_mul(0x0000_0100_0000_01b3)
}

#[inline(always)]
fn fnv1a_bytes(mut h: u64, data: &[u8]) -> u64 {
    let mut i = 0usize;
    while i < data.len() {
        h ^= data[i] as u64;
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
        i += 1;
    }
    h
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

/// Deterministic synthetic H.264 slice macroblock syntax element stream + SPS/PPS headers.
#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut bitstream = [0u8; 4096];
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;

    // 1. Spec boundary vectors for ue(v) and se(v)
    let ue_vectors: [u32; 14] = [0, 1, 2, 3, 7, 8, 15, 31, 63, 255, 1023, 65535, 131072, 1048575];
    let se_vectors: [i32; 15] = [
        0, 1, -1, 2, -2, 3, -3, 12, -12, 127, -128, 1024, -1024, 32767, -32768,
    ];

    // 2. Generate 120 macroblocks of H.264 slice syntax elements
    const NUM_MB: usize = 120;
    let mut mb_type = [0u32; NUM_MB];
    let mut mb_intra = [false; NUM_MB];
    let mut mb_cbp = [0u8; NUM_MB];
    let mut mb_qp_delta = [0i32; NUM_MB];
    let mut ref_idx_l0 = [0u32; NUM_MB];
    let mut mvd_x = [0i32; NUM_MB];
    let mut mvd_y = [0i32; NUM_MB];
    let mut coeff_run = [0u32; NUM_MB];
    let mut coeff_level = [0i32; NUM_MB];

    let mut rng: u64 = 0x4832_3634_4547_4f4c;
    let mut i = 0usize;
    while i < NUM_MB {
        let r0 = splitmix64(&mut rng);
        let r1 = splitmix64(&mut rng);
        let is_intra = (r0 & 7) == 0;
        mb_intra[i] = is_intra;
        mb_type[i] = if is_intra {
            ((r0 >> 4) % 25) as u32
        } else {
            ((r0 >> 4) % 5) as u32
        };
        // Valid H.264 CBP values: 0..47
        mb_cbp[i] = ((r0 >> 12) % 48) as u8;
        // QP delta concentrated near zero
        let raw_qp = ((r1 & 0x1f) as i32) - 16;
        mb_qp_delta[i] = raw_qp / 4;
        ref_idx_l0[i] = if (r1 & 0x20) == 0 {
            0
        } else {
            ((r1 >> 8) & 3) as u32
        };
        // Motion vector differential (heavy-tailed small values + occasional large jump)
        let mag_x = if (r1 & 0x40) != 0 {
            ((r1 >> 16) & 0xff) as i32
        } else {
            ((r1 >> 16) & 0x07) as i32
        };
        let mag_y = if (r1 & 0x80) != 0 {
            ((r1 >> 24) & 0x7f) as i32
        } else {
            ((r1 >> 24) & 0x05) as i32
        };
        mvd_x[i] = if (r0 & 0x100) != 0 { -mag_x } else { mag_x };
        mvd_y[i] = if (r0 & 0x200) != 0 { -mag_y } else { mag_y };
        coeff_run[i] = ((r1 >> 32) & 0x0f) as u32;
        let lvl = (((r1 >> 40) & 0x1f) as i32) + 1;
        coeff_level[i] = if (r0 & 0x400) != 0 { -lvl } else { lvl };
        i += 1;
    }

    // Encode pass
    let (bytes_len, bits_len) = {
        let mut w = BitWriter::new(&mut bitstream);

        // Encode SPS-like syntax header
        let sps_fields: [u32; 8] = [0, 4, 0, 2, 1, 119, 67, 0];
        let mut k = 0usize;
        while k < sps_fields.len() {
            if !write_ue(&mut w, sps_fields[k]) {
                return 0xdead_0001;
            }
            k += 1;
        }
        // PPS qp_init & chroma_qp_index_offset
        if !write_se(&mut w, -2) || !write_se(&mut w, 3) {
            return 0xdead_0002;
        }

        // Encode boundary vectors
        k = 0;
        while k < ue_vectors.len() {
            if !write_ue(&mut w, ue_vectors[k]) {
                return 0xdead_0003;
            }
            k += 1;
        }
        k = 0;
        while k < se_vectors.len() {
            if !write_se(&mut w, se_vectors[k]) {
                return 0xdead_0004;
            }
            k += 1;
        }

        // Encode slice macroblock stream
        i = 0;
        while i < NUM_MB {
            if !write_ue(&mut w, mb_type[i])
                || !write_me_cbp(&mut w, mb_cbp[i], mb_intra[i])
                || !write_se(&mut w, mb_qp_delta[i])
            {
                return 0xdead_0005;
            }
            if !mb_intra[i] {
                let ref_range = if (i & 1) == 0 { 1 } else { 4 };
                let r_val = if ref_range == 1 {
                    ref_idx_l0[i] & 1
                } else {
                    ref_idx_l0[i]
                };
                if !write_te(&mut w, r_val, ref_range)
                    || !write_se(&mut w, mvd_x[i])
                    || !write_se(&mut w, mvd_y[i])
                {
                    return 0xdead_0006;
                }
            }
            if !write_ue(&mut w, coeff_run[i]) || !write_se(&mut w, coeff_level[i]) {
                return 0xdead_0007;
            }
            i += 1;
        }

        if !w.write_rbsp_trailing_bits() {
            return 0xdead_0008;
        }
        (w.bytes_written(), w.bits_written())
    };

    hash = fnv1a_u64(hash, bytes_len as u64);
    hash = fnv1a_u64(hash, bits_len as u64);
    hash = fnv1a_bytes(hash, &bitstream[..bytes_len]);

    // Decode & verify bit-exact round-trip
    let mut r = BitReader::new(&bitstream[..bytes_len]);
    let sps_expected: [u32; 8] = [0, 4, 0, 2, 1, 119, 67, 0];
    let mut k = 0usize;
    while k < sps_expected.len() {
        match read_ue(&mut r) {
            Some(v) if v == sps_expected[k] => hash = fnv1a_u64(hash, v as u64),
            _ => return 0xdead_0101,
        }
        k += 1;
    }
    if read_se(&mut r) != Some(-2) || read_se(&mut r) != Some(3) {
        return 0xdead_0102;
    }

    k = 0;
    while k < ue_vectors.len() {
        match read_ue(&mut r) {
            Some(v) if v == ue_vectors[k] => hash = fnv1a_u64(hash, v as u64),
            _ => return 0xdead_0103,
        }
        k += 1;
    }
    k = 0;
    while k < se_vectors.len() {
        match read_se(&mut r) {
            Some(v) if v == se_vectors[k] => hash = fnv1a_u64(hash, v as u64),
            _ => return 0xdead_0104,
        }
        k += 1;
    }

    i = 0;
    while i < NUM_MB {
        let dec_type = match read_ue(&mut r) {
            Some(v) => v,
            None => return 0xdead_0105,
        };
        let dec_cbp = match read_me_cbp(&mut r, mb_intra[i]) {
            Some(v) => v,
            None => return 0xdead_0106,
        };
        let dec_qp = match read_se(&mut r) {
            Some(v) => v,
            None => return 0xdead_0107,
        };
        if dec_type != mb_type[i] || dec_cbp != mb_cbp[i] || dec_qp != mb_qp_delta[i] {
            return 0xdead_0108;
        }
        hash = fnv1a_u64(hash, (dec_type as u64) ^ ((dec_cbp as u64) << 16) ^ ((dec_qp as i64) as u64));

        if !mb_intra[i] {
            let ref_range = if (i & 1) == 0 { 1 } else { 4 };
            let expected_ref = if ref_range == 1 {
                ref_idx_l0[i] & 1
            } else {
                ref_idx_l0[i]
            };
            let dec_ref = match read_te(&mut r, ref_range) {
                Some(v) => v,
                None => return 0xdead_0109,
            };
            let dec_x = match read_se(&mut r) {
                Some(v) => v,
                None => return 0xdead_010a,
            };
            let dec_y = match read_se(&mut r) {
                Some(v) => v,
                None => return 0xdead_010b,
            };
            if dec_ref != expected_ref || dec_x != mvd_x[i] || dec_y != mvd_y[i] {
                return 0xdead_010c;
            }
            hash = fnv1a_u64(hash, (dec_ref as u64) ^ ((dec_x as u64) << 8) ^ ((dec_y as u64) << 24));
        }

        let dec_run = match read_ue(&mut r) {
            Some(v) => v,
            None => return 0xdead_010d,
        };
        let dec_lvl = match read_se(&mut r) {
            Some(v) => v,
            None => return 0xdead_010e,
        };
        if dec_run != coeff_run[i] || dec_lvl != coeff_level[i] {
            return 0xdead_010f;
        }
        hash = fnv1a_u64(hash, (dec_run as u64) ^ ((dec_lvl as u64) << 12));
        i += 1;
    }

    if !r.read_rbsp_trailing_bits() || r.bit_position() != bytes_len * 8 {
        return 0xdead_0110;
    }

    hash
}
