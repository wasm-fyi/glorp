mod adpcm;
mod qmf;

use adpcm::G722Codec;
use crc32fast::Hasher as Crc32Hasher;
use qmf::{QmfRx, QmfTx};
use xxhash_rust::xxh64::xxh64;

const NUM_SAMPLES: usize = 8192; // 512 ms wideband 16 kHz audio -> 4,096 G.722 octets

#[inline]
fn sin_approx(x: f64) -> f64 {
    // Accurate range-reduced Bhaskara/Chebyshev-7 sine (pure, zero libm imports)
    let two_pi = 6.283185307179586;
    let pi = 3.141592653589793;
    let mut t = x % two_pi;
    if t > pi {
        t -= two_pi;
    } else if t < -pi {
        t += two_pi;
    }
    let sign = if t < 0.0 {
        t = -t;
        -1.0
    } else {
        1.0
    };
    if t > pi * 0.5 {
        t = pi - t;
    }
    let t2 = t * t;
    let s = t * (1.0 - t2 * (0.1666666666666 - t2 * (0.0083333333333 - t2 * 0.0001984126984)));
    sign * s
}

fn synthesize_wideband_speech(pcm: &mut [i32]) {
    let sr = 16000.0;
    let two_pi = 6.283185307179586;
    let mut rng: u64 = 0x47373232_53504348;

    for i in 0..pcm.len() {
        let t = (i as f64) / sr;
        // Voiced formant-rich vowel body (0..4 kHz) + wideband fricative sibilance (4..7 kHz)
        let f0 = 138.0 + 18.0 * sin_approx(two_pi * 3.1 * t);
        let voiced = 0.42 * sin_approx(two_pi * f0 * t)
            + 0.28 * sin_approx(two_pi * 540.0 * t)
            + 0.16 * sin_approx(two_pi * 1480.0 * t)
            + 0.09 * sin_approx(two_pi * 2650.0 * t);

        // High-band sibilant chime bursts around 4.8 kHz and 5.9 kHz
        let burst = if (i / 1024) % 2 == 1 {
            0.22 * sin_approx(two_pi * 4850.0 * t) + 0.12 * sin_approx(two_pi * 5920.0 * t)
        } else {
            0.04 * sin_approx(two_pi * 4600.0 * t)
        };

        rng = rng.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        let dither = (((rng >> 48) as i32) - 32768) as f64 / 32768.0 * 0.008;

        let s = (voiced + burst + dither) * 14000.0;
        pcm[i] = (s as i32).clamp(-32767, 32767);
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut input = vec![0i32; NUM_SAMPLES];
    synthesize_wideband_speech(&mut input);

    let mut qmf_tx = QmfTx::new();
    let mut qmf_rx = QmfRx::new();
    let mut enc = G722Codec::new();
    let mut dec = G722Codec::new();

    let num_pairs = NUM_SAMPLES / 2;
    let mut bitstream = vec![0u8; num_pairs];
    let mut decoded = vec![0i32; NUM_SAMPLES];

    // Encode 16 kHz wideband PCM -> 64 kbps G.722 subband ADPCM octets
    for p in 0..num_pairs {
        let (xlo, xhi) = qmf_tx.analyze(input[p * 2], input[p * 2 + 1]);
        bitstream[p] = enc.encode_pair(xlo, xhi);
    }

    // Decode 64 kbps G.722 octets -> 16 kHz reconstructed PCM
    for p in 0..num_pairs {
        let (rlo, rhi) = dec.decode_pair(bitstream[p]);
        let (s0, s1) = qmf_rx.synthesize(rlo, rhi);
        decoded[p * 2] = s0;
        decoded[p * 2 + 1] = s1;
    }

    // Compute bitstream integrity via real crc32fast & xxhash-rust
    let mut crc = Crc32Hasher::new();
    crc.update(&bitstream);
    let crc_val = crc.finalize();
    let xxh = xxh64(&bitstream, 0x7220_0064);

    // Compute reconstructed PCM energy & waveform checksum (skipping 24-sample QMF startup)
    let mut dec_bytes = Vec::with_capacity((NUM_SAMPLES - 48) * 2);
    let mut energy_sum: i64 = 0;
    for i in 24..(NUM_SAMPLES - 24) {
        let v = decoded[i] as i16;
        dec_bytes.extend_from_slice(&v.to_le_bytes());
        energy_sum += (v as i64) * (v as i64);
    }
    let pcm_hash = xxh64(&dec_bytes, xxh ^ (crc_val as u64));

    let mut h = pcm_hash ^ ((crc_val as u64) << 32);
    h ^= (energy_sum as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
    h
}
