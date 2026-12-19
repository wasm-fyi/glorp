mod acelp;
mod lpc;
mod ltp;
mod perceptual;

use acelp::{reset_acelp_arena, search_acelp_4pulses};
use crc32fast::Hasher as Crc32Hasher;
use lpc::{
    compute_lpc10, cos_approx, lpc_to_lsp, lsp_to_lpc, quantize_lsp, sin_approx, FRAME_LEN,
    LPC_ORDER, NUM_SUBFRAMES, SUBFRAME_LEN,
};
use ltp::{closed_loop_ltp, open_loop_pitch, EXC_HIST_LEN};
use perceptual::{build_acelp_corr, compute_weighted_impulse, residual_filter, syn_filter};
use xxhash_rust::xxh64::xxh64;

const NUM_FRAMES: usize = 48; // 48 * 160 = 7,680 samples (960 ms @ 8 kHz)
const TOTAL_SAMPLES: usize = NUM_FRAMES * FRAME_LEN;

fn synthesize_narrowband_speech(pcm: &mut [f32; TOTAL_SAMPLES]) {
    let sr = 8000.0f32;
    let two_pi = 6.2831853f32;
    let mut rng: u64 = 0x4143454C_50384B48;

    // Formant-shaped synthetic voiced/fricative utterance
    let mut z1 = 0.0f32;
    let mut z2 = 0.0f32;
    let mut z3 = 0.0f32;
    let mut z4 = 0.0f32;
    let mut glottal_ph = 0.0f32;

    for i in 0..TOTAL_SAMPLES {
        let t = i as f32 / sr;
        let f0 = 128.0 + 22.0 * sin_approx(two_pi * 2.2 * t);
        glottal_ph += f0 / sr;
        if glottal_ph >= 1.0 {
            glottal_ph -= 1.0;
        }
        // Glottal pulse train + unvoiced aspiration during consonant windows
        let pulse = if glottal_ph < 0.14 {
            sin_approx(3.14159265 * glottal_ph / 0.14)
        } else {
            -0.08
        };

        rng = rng.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        let noise = (((rng >> 40) as i32) as f32 / 8388608.0 - 1.0) * 0.18;
        let is_unvoiced = (i / 1280) % 4 == 3;
        let exc = if is_unvoiced { noise * 2.0 } else { pulse + noise * 0.15 };

        // Two time-varying vocal-tract cascade resonators (F1 + F2)
        let u = (i as f32) / (TOTAL_SAMPLES as f32);
        let f1 = 420.0 + 260.0 * sin_approx(two_pi * 1.1 * u);
        let f2 = 1250.0 + 750.0 * cos_approx(two_pi * 1.4 * u);
        let r1 = 0.94f32;
        let r2 = 0.91f32;
        let a11 = -2.0 * r1 * cos_approx(two_pi * f1 / sr);
        let a21 = r1 * r1;
        let a12 = -2.0 * r2 * cos_approx(two_pi * f2 / sr);
        let a22 = r2 * r2;

        let y1 = exc - a11 * z1 - a21 * z2;
        z2 = z1;
        z1 = y1;
        let y2 = y1 - a12 * z3 - a22 * z4;
        z4 = z3;
        z3 = y2;

        pcm[i] = (y2 * 1800.0).clamp(-16000.0, 16000.0);
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_acelp_arena();

    let mut speech = vec![0.0f32; TOTAL_SAMPLES];
    let speech_arr: &mut [f32; TOTAL_SAMPLES] = (&mut speech[..]).try_into().unwrap();
    synthesize_narrowband_speech(speech_arr);

    let mut decoded = vec![0.0f32; TOTAL_SAMPLES];
    let mut packet_stream = Vec::with_capacity(NUM_FRAMES * 40);

    // Encoder & decoder excitation ring history + filter memories
    let mut enc_exc = [0.0f32; EXC_HIST_LEN + FRAME_LEN];
    let mut dec_exc = [0.0f32; EXC_HIST_LEN + FRAME_LEN];
    let mut enc_syn_mem = [0.0f32; LPC_ORDER];
    let mut dec_syn_mem = [0.0f32; LPC_ORDER];
    let mut res_hist = [0.0f32; LPC_ORDER];
    let mut prev_q_lsp = [0.9, 0.75, 0.55, 0.35, 0.12, -0.1, -0.32, -0.52, -0.72, -0.88];

    let mut phi = [0.0f32; SUBFRAME_LEN * SUBFRAME_LEN];
    let mut d = [0.0f32; SUBFRAME_LEN];

    for fr in 0..NUM_FRAMES {
        let fbase = fr * FRAME_LEN;
        let frame_slice: &[f32; FRAME_LEN] = (&speech[fbase..fbase + FRAME_LEN]).try_into().unwrap();

        // 1. LPC-10 analysis -> LSP -> quantized LSP
        let a_raw = compute_lpc10(frame_slice);
        let lsp_raw = lpc_to_lsp(&a_raw);
        let (lsp_idx, q_lsp) = quantize_lsp(&lsp_raw);
        packet_stream.extend_from_slice(&lsp_idx);

        // Shift excitation history left by FRAME_LEN
        enc_exc.copy_within(FRAME_LEN..(EXC_HIST_LEN + FRAME_LEN), 0);
        dec_exc.copy_within(FRAME_LEN..(EXC_HIST_LEN + FRAME_LEN), 0);

        // Compute open-loop residual for open-loop pitch lag estimation
        let mut ol_res = [0.0f32; FRAME_LEN];
        let a_q_end = lsp_to_lpc(&q_lsp);
        residual_filter(&a_q_end, &res_hist, frame_slice, &mut ol_res);
        res_hist.copy_from_slice(&frame_slice[(FRAME_LEN - LPC_ORDER)..]);
        enc_exc[EXC_HIST_LEN..(EXC_HIST_LEN + FRAME_LEN)].copy_from_slice(&ol_res);
        let open_lag = open_loop_pitch(&enc_exc, EXC_HIST_LEN, FRAME_LEN);

        // 2. Process 4 x 40-sample subframes
        for sf in 0..NUM_SUBFRAMES {
            let sf_off = sf * SUBFRAME_LEN;
            let alpha = (sf as f32 + 1.0) / (NUM_SUBFRAMES as f32);
            let mut interp_lsp = [0.0f32; LPC_ORDER];
            for k in 0..LPC_ORDER {
                interp_lsp[k] = prev_q_lsp[k] + (q_lsp[k] - prev_q_lsp[k]) * alpha;
            }
            let a_sub = lsp_to_lpc(&interp_lsp);
            let h = compute_weighted_impulse(&a_sub, 0.90);

            // Target signal: subframe residual passed through 1/A(z/0.9) minus zero-input ring
            let mut target = [0.0f32; SUBFRAME_LEN];
            let mut zis = [0.0f32; SUBFRAME_LEN];
            let mut tmp_mem = enc_syn_mem;
            let zeros = [0.0f32; SUBFRAME_LEN];
            syn_filter(&a_sub, &zeros, &mut zis, &mut tmp_mem);
            for i in 0..SUBFRAME_LEN {
                target[i] = frame_slice[sf_off + i] - zis[i];
            }

            // Closed-loop adaptive LTP codebook search
            let exc_pos = EXC_HIST_LEN + sf_off;
            let (lag, q_gp, y_ltp, v_ltp) =
                closed_loop_ltp(&enc_exc, exc_pos, open_lag, &h, &target);

            let mut target2 = [0.0f32; SUBFRAME_LEN];
            for i in 0..SUBFRAME_LEN {
                target2[i] = target[i] - q_gp * y_ltp[i];
            }

            // Build correlation matrix Phi & d, then search 4-pulse ACELP codebook
            build_acelp_corr(&h, &target2, &mut phi, &mut d);
            let (code, c_exc) = search_acelp_4pulses(&phi, &d, &h, &target2);

            // Pack subframe parameters (lag, q_gp, pulse positions + signs, q_gc)
            packet_stream.push(lag as u8);
            packet_stream.push(((q_gp / 1.2) * 15.0 + 0.5) as u8);
            packet_stream.extend_from_slice(&code.pos);
            let sign_mask: u8 = ((code.sign[0] > 0) as u8)
                | (((code.sign[1] > 0) as u8) << 1)
                | (((code.sign[2] > 0) as u8) << 2)
                | (((code.sign[3] > 0) as u8) << 3);
            packet_stream.push(sign_mask);
            packet_stream.push(code.q_gain_idx);

            // Update encoder excitation & synthesis filter state
            let mut total_exc = [0.0f32; SUBFRAME_LEN];
            for i in 0..SUBFRAME_LEN {
                total_exc[i] = q_gp * v_ltp[i] + code.gain * c_exc[i];
                enc_exc[exc_pos + i] = total_exc[i];
            }
            let mut enc_syn_sf = [0.0f32; SUBFRAME_LEN];
            syn_filter(&a_sub, &total_exc, &mut enc_syn_sf, &mut enc_syn_mem);

            // Decoder reconstruction from quantized packet parameters
            let mut dec_v = [0.0f32; SUBFRAME_LEN];
            for n in 0..SUBFRAME_LEN {
                let idx = n % lag;
                dec_v[n] = dec_exc[exc_pos - lag + idx];
            }
            let mut dec_total_exc = [0.0f32; SUBFRAME_LEN];
            for n in 0..SUBFRAME_LEN {
                dec_total_exc[n] = q_gp * dec_v[n];
            }
            for r in 0..4 {
                let p = (code.pos[r] as usize) * 4 + r;
                dec_total_exc[p] += code.gain * (code.sign[r] as f32);
            }
            dec_exc[exc_pos..(exc_pos + SUBFRAME_LEN)].copy_from_slice(&dec_total_exc);

            syn_filter(
                &a_sub,
                &dec_total_exc,
                &mut decoded[fbase + sf_off..fbase + sf_off + SUBFRAME_LEN],
                &mut dec_syn_mem,
            );
        }

        prev_q_lsp = q_lsp;
    }

    let mut crc = Crc32Hasher::new();
    crc.update(&packet_stream);
    let pkt_crc = crc.finalize();
    let pkt_xxh = xxh64(&packet_stream, 0xACE1_9876);

    // Quantize synthesized speech waveform to 16-bit PCM for cross-engine bit-exactness
    let mut pcm_bytes = Vec::with_capacity(TOTAL_SAMPLES * 2);
    let mut dec_energy: i64 = 0;
    for &s in &decoded {
        let q = (s as i32).clamp(-32767, 32767) as i16;
        pcm_bytes.extend_from_slice(&q.to_le_bytes());
        dec_energy += ((q as i64) * (q as i64)) >> 10;
    }
    let wav_xxh = xxh64(&pcm_bytes, pkt_xxh ^ (pkt_crc as u64));

    let mut h = wav_xxh ^ ((pkt_crc as u64) << 32);
    h ^= (dec_energy as u64).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    h
}
