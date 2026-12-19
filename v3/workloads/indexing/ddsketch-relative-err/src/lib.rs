mod sketch;

use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use sketch::DDSketch;
use smallvec::SmallVec;
use xxhash_rust::xxh64::xxh64;

#[inline]
fn unit_f64(rng: &mut ChaCha8Rng) -> f64 {
    // 53-bit deterministic uniform in (0, 1]
    let u = (rng.next_u64() >> 11) | 1;
    (u as f64) / ((1u64 << 53) as f64)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng = ChaCha8Rng::seed_from_u64(0x5A17_DD5C_E7C4_0001);
    let mut shard_a = DDSketch::new(0.01, 2048);
    let mut shard_b = DDSketch::new(0.01, 2048);

    const N: usize = 24_000;
    let mut ground_truth = Vec::with_capacity(N);

    // Synthesize multimodal + heavy-tailed Pareto latency samples (microseconds to seconds)
    for i in 0..N {
        let u = unit_f64(&mut rng);
        let sample = match i % 5 {
            0 => {
                // Fast cache hits: 12..80 us
                12.0 + 68.0 * u * u
            }
            1 | 2 => {
                // Typical RPC latency: log-normal-like spread 150..2500 us
                150.0 * (2.718281828459045f64).powf(2.8 * u)
            }
            3 => {
                // Heavy-tailed Pareto tail: x_m / u^(1/alpha_p)
                500.0 / u.powf(0.85)
            }
            _ => {
                // Occasional GC / IO stall spikes + tiny negative jitter check
                if (i & 31) == 31 {
                    -0.05 * u
                } else {
                    2000.0 / (u + 0.002)
                }
            }
        };

        ground_truth.push(sample);
        if (i & 1) == 0 {
            shard_a.add(sample);
        } else {
            shard_b.add(sample);
        }
    }

    shard_a.merge(&shard_b);
    ground_truth.sort_by(|a, b| a.total_cmp(b));

    let quantiles: SmallVec<[f64; 8]> = SmallVec::from_slice(&[0.50, 0.75, 0.90, 0.95, 0.99, 0.995, 0.999]);
    let mut digest_buf = Vec::with_capacity(128);
    let mut bounded_ok = 0u32;

    for &q in &quantiles {
        let est = shard_a.quantile(q);
        let idx = ((q * ((N - 1) as f64)).floor() as usize).min(N - 1);
        let exact = ground_truth[idx];
        let rel_err = if exact.abs() > 1e-6 {
            (est - exact).abs() / exact.abs()
        } else {
            0.0
        };
        if rel_err <= 0.015 {
            bounded_ok += 1;
        }
        // Quantize to microsecond-scaled integers before hashing so tiny float rounding stays exact
        let est_scaled = (est * 1000.0).round() as i64;
        digest_buf.extend_from_slice(&est_scaled.to_le_bytes());
    }

    digest_buf.extend_from_slice(&shard_a.total_count().to_le_bytes());
    digest_buf.extend_from_slice(&shard_a.pos_store.simd_bucket_signature().to_le_bytes());
    digest_buf.extend_from_slice(&shard_a.neg_store.simd_bucket_signature().to_le_bytes());
    digest_buf.extend_from_slice(&bounded_ok.to_le_bytes());
    digest_buf.extend_from_slice(&(shard_a.pos_store.bins.len() as u64).to_le_bytes());

    xxh64(&digest_buf, 0x9E37_79B9_7F4A_7C15)
}
