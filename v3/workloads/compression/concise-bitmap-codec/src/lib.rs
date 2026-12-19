mod concise;

use concise::{BitOp, ConciseSet, wah_word_count};
use xxhash_rust::xxh64::xxh64;

extern "C" {
    fn concise_guard_stream(ptr: *const u32, len: u32, max_words: u32) -> i32;
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

/// Generate semi-sparse sorted integer sets (clustered intervals + isolated singletons)
/// where CONCISE's 1-bit-flipped fill words significantly beat WAH.
fn gen_semi_sparse_set(count: usize, domain: u32, seed: u64, stride_bias: u32) -> Vec<u32> {
    let mut rng = seed;
    let mut out = Vec::with_capacity(count);
    let mut pos: u32 = (splitmix64(&mut rng) as u32) % 97;
    while out.len() < count && pos < domain {
        out.push(pos);
        let r = splitmix64(&mut rng);
        if (r & 3) == 0 {
            // Dense local cluster (produces 1-fills and almost-full literals)
            let run_len = 1 + ((r >> 4) % 45) as u32;
            for _ in 0..run_len {
                pos += 1;
                if out.len() >= count || pos >= domain {
                    break;
                }
                if (splitmix64(&mut rng) & 15) != 0 {
                    out.push(pos);
                }
            }
            pos += 32 + ((splitmix64(&mut rng) as u32) % stride_bias);
        } else {
            // Isolated singletons separated by multiple 31-bit blocks (CONCISE mixed-fill sweet spot!)
            pos += 62 + ((r >> 8) as u32 % stride_bias);
        }
    }
    out
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let set_a = gen_semi_sparse_set(2400, 310_000, 0xC04C_15E0_0001, 220);
    let set_b = gen_semi_sparse_set(2200, 310_000, 0xC04C_15E0_0002, 180);
    let set_c = gen_semi_sparse_set(1800, 310_000, 0xC04C_15E0_0003, 300);

    let ca = ConciseSet::from_sorted_slice(&set_a);
    let cb = ConciseSet::from_sorted_slice(&set_b);
    let cc = ConciseSet::from_sorted_slice(&set_c);

    // Verify lossless decode roundtrip
    if ca.to_vec() != set_a || cb.to_vec() != set_b || cc.to_vec() != set_c {
        return 0xDEAD_5001;
    }

    // Verify CONCISE achieves strictly fewer words than WAH on semi-sparse sets
    let wah_a = wah_word_count(&set_a);
    if ca.words.len() >= wah_a {
        return 0xDEAD_5002;
    }

    // Verify Wasm 3.0 exception-guarded stream validator on valid streams
    let g_a = unsafe { concise_guard_stream(ca.words.as_ptr(), ca.words.len() as u32, 20_000) };
    let g_b = unsafe { concise_guard_stream(cb.words.as_ptr(), cb.words.len() as u32, 20_000) };
    if g_a < 0 || g_b < 0 {
        return 0xDEAD_5003;
    }

    // Exercise Wasm 3.0 exception tags ($tag_corrupt_word and $tag_span_overrun) caught via try_table
    let corrupt_words: [u32; 2] = [0x8000_0001, 0x7FFF_FFFF];
    let err_corrupt = unsafe { concise_guard_stream(corrupt_words.as_ptr(), 2, 100) };
    let overrun_words: [u32; 1] = [0x0001_0000]; // fill count = 65537 > max_words=100
    let err_overrun = unsafe { concise_guard_stream(overrun_words.as_ptr(), 1, 100) };
    if err_corrupt >= 0 || err_overrun >= 0 {
        return 0xDEAD_5004;
    }

    // Composable compressed set operations: (A & B) | (C \ A)
    let c_and = ca.combine(&cb, BitOp::And);
    let c_diff = cc.combine(&ca, BitOp::AndNot);
    let c_res = c_and.combine(&c_diff, BitOp::Or);

    let g_res = unsafe { concise_guard_stream(c_res.words.as_ptr(), c_res.words.len() as u32, 20_000) };
    if g_res < 0 {
        return 0xDEAD_5005;
    }

    // Verify algebraic set result against plain sorted-vec oracle
    let dec_res = c_res.to_vec();
    let mut oracle = Vec::new();
    for &x in &set_a {
        if set_b.binary_search(&x).is_ok() {
            oracle.push(x);
        }
    }
    for &x in &set_c {
        if set_a.binary_search(&x).is_err() {
            oracle.push(x);
        }
    }
    oracle.sort_unstable();
    oracle.dedup();
    if dec_res != oracle {
        return 0xDEAD_5006;
    }

    let mut digest_buf = Vec::with_capacity(c_res.words.len() * 4 + 32);
    for &w in &c_res.words {
        digest_buf.extend_from_slice(&w.to_le_bytes());
    }
    digest_buf.extend_from_slice(&(ca.words.len() as u32).to_le_bytes());
    digest_buf.extend_from_slice(&(wah_a as u32).to_le_bytes());
    digest_buf.extend_from_slice(&g_a.to_le_bytes());
    digest_buf.extend_from_slice(&g_res.to_le_bytes());
    digest_buf.extend_from_slice(&err_corrupt.to_le_bytes());
    digest_buf.extend_from_slice(&err_overrun.to_le_bytes());
    digest_buf.extend_from_slice(&c_res.total_blocks().to_le_bytes());

    xxh64(&digest_buf, 0xC04C_15E0_6464)
}
