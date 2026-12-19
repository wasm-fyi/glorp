mod crossover;
mod decoder;
mod sh;

use crossover::DualBandCrossover16;
use decoder::{encode_sources, HoaDomeDecoder, NUM_SPEAKERS};
use glam::{Quat, Vec3};
use sh::HoaRotator;
use xxhash_rust::xxh3::xxh3_64;

const SAMPLE_RATE: f32 = 48000.0;
const TOTAL_FRAMES: usize = 1024;
const BLOCK_SIZE: usize = 32;

/// Generates 6 deterministic audio voices (harmonic tones + transient clicks)
#[inline]
fn synth_voices(frame: usize) -> [f32; 6] {
    let t = (frame as f32) / SAMPLE_RATE;
    let freqs = [110.0f32, 220.0, 329.63, 440.0, 587.33, 880.0];
    let mut out = [0.0f32; 6];
    for i in 0..6 {
        let ph = 2.0 * core::f32::consts::PI * freqs[i] * t;
        let mod_env = 0.65 + 0.35 * libm::sinf(t * (3.0 + i as f32));
        out[i] = mod_env * (0.6 * libm::sinf(ph) + 0.25 * libm::sinf(2.0 * ph + 0.4));
        if ((frame + i * 19) & 127) < 3 {
            out[i] += 0.35;
        }
    }
    out
}

/// Computes moving 3D unit vectors for the 6 spatial sound sources
#[inline]
fn moving_directions(frame: usize) -> [Vec3; 6] {
    let t = (frame as f32) / SAMPLE_RATE;
    let mut dirs = [Vec3::X; 6];
    for i in 0..6 {
        let speed = 1.5 + (i as f32) * 0.65;
        let az = t * speed * 12.0 + (i as f32) * 1.0471975;
        let el = 0.55 * libm::sinf(t * speed * 5.0 + (i as f32) * 0.9);
        let ce = libm::cosf(el);
        dirs[i] = Vec3::new(ce * libm::cosf(az), ce * libm::sinf(az), libm::sinf(el));
    }
    dirs
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut crossover = DualBandCrossover16::new(SAMPLE_RATE, 700.0);
    let mut dome = HoaDomeDecoder::new(SAMPLE_RATE);

    let mut pcm_bytes = [0u8; TOTAL_FRAMES * 4 + NUM_SPEAKERS * 2];
    let mut spk_feeds = [0.0f32; NUM_SPEAKERS];

    let mut rotator = HoaRotator::from_quat(Quat::IDENTITY);

    for frame in 0..TOTAL_FRAMES {
        if (frame & (BLOCK_SIZE - 1)) == 0 {
            let t = (frame as f32) / SAMPLE_RATE;
            let head_q = Quat::from_euler(
                glam::EulerRot::ZYX,
                0.85 * libm::sinf(t * 9.0),
                0.28 * libm::cosf(t * 6.5),
                0.15 * libm::sinf(t * 4.2),
            );
            rotator = HoaRotator::from_quat(head_q);
        }

        let voices = synth_voices(frame);
        let dirs = moving_directions(frame);
        let hoa = encode_sources(&dirs, &voices);
        let rotated = rotator.rotate(&hoa);
        let (low, high) = crossover.split(&rotated);
        let stereo = dome.decode_and_binauralize(&low, &high, &mut spk_feeds);

        // Quantize stereo binaural output to signed 16-bit PCM (uses sign-ext / sat-f2i)
        let l_q = (stereo[0] * 16384.0).clamp(-32768.0, 32767.0) as i32 as i16;
        let r_q = (stereo[1] * 16384.0).clamp(-32768.0, 32767.0) as i32 as i16;
        let l_bytes = l_q.to_le_bytes();
        let r_bytes = r_q.to_le_bytes();
        let off = frame * 4;
        pcm_bytes[off] = l_bytes[0];
        pcm_bytes[off + 1] = l_bytes[1];
        pcm_bytes[off + 2] = r_bytes[0];
        pcm_bytes[off + 3] = r_bytes[1];
    }

    // Also include final 20-speaker dome feeds in hashed buffer
    let tail_off = TOTAL_FRAMES * 4;
    for s in 0..NUM_SPEAKERS {
        let q = (spk_feeds[s] * 16384.0).clamp(-32768.0, 32767.0) as i32 as i16;
        let b = q.to_le_bytes();
        pcm_bytes[tail_off + s * 2] = b[0];
        pcm_bytes[tail_off + s * 2 + 1] = b[1];
    }

    xxh3_64(&pcm_bytes)
}
