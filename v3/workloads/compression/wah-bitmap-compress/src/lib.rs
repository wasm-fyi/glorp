mod wah;

use crc32fast::Hasher as Crc32;
use wah::{WahBitmap, LIT_MASK};
use xxhash_rust::xxh3::xxh3_64;
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "wah64_rt")]
extern "C" {
    fn wah64_reset();
    fn wah64_upload(src32: *const u64, words: u32, dst64: i64);
    fn wah64_clone_stream(dst64: i64, src64: i64, words: u32);
    fn wah64_download(src64: i64, words: u32, dst32: *mut u64);
    fn wah64_tail_binop(
        a64: i64,
        a_words: u32,
        b64: i64,
        b_words: u32,
        out64: i64,
        op: i32,
    ) -> u32;
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

fn gen_raw_column_bitmap(raw_words: usize, kind: usize, seed: u64) -> Vec<u64> {
    let mut raw = vec![0u64; raw_words];
    let mut rng = seed;
    match kind {
        0 => {
            // Very sparse predicate: clusters of 1-runs separated by long 0-fills
            let mut i = 120usize;
            while i < raw_words {
                let run = 4 + (splitmix64(&mut rng) as usize % 20);
                for k in 0..run {
                    if i + k < raw_words {
                        raw[i + k] = LIT_MASK;
                    }
                }
                i += 250 + (splitmix64(&mut rng) as usize % 400);
            }
        }
        1 => {
            // Sparse point hits + periodic dense slice
            let mut i = 0usize;
            while i < raw_words {
                if (i % 512) >= 480 {
                    raw[i] = LIT_MASK;
                } else if (splitmix64(&mut rng) & 31) == 0 {
                    raw[i] = splitmix64(&mut rng) & LIT_MASK;
                }
                i += 1;
            }
        }
        2 => {
            // Sorted ID clusters (like database status = ACTIVE)
            for w in 0..raw_words {
                if (w / 64) % 5 == 1 {
                    raw[w] = LIT_MASK;
                } else if (w & 63) == 7 {
                    raw[w] = 0x0010_0040_0001_0008u64 & LIT_MASK;
                }
            }
        }
        _ => {
            // Inverted / mixed dense predicate
            for w in 0..raw_words {
                let r = splitmix64(&mut rng);
                if (w % 300) < 90 {
                    raw[w] = LIT_MASK;
                } else if (r & 15) == 0 {
                    raw[w] = r & LIT_MASK;
                }
            }
        }
    }
    raw
}

fn gen_sorted_id_bitmap(total_raw_words: u64, seed: u64) -> WahBitmap {
    let mut ids = Vec::new();
    let mut rng = seed;
    let total_bits = total_raw_words * 63;
    let mut pos = 50u64;
    while pos < total_bits {
        let cluster = 63 + (splitmix64(&mut rng) % 300);
        for d in 0..cluster {
            if pos + d < total_bits {
                ids.push(pos + d);
            }
        }
        pos += cluster + 1200 + (splitmix64(&mut rng) % 8000);
    }
    WahBitmap::from_sorted_ids(&ids, total_raw_words)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { wah64_reset() };

    const RAW_WORDS: usize = 8192; // 8192 * 63 = 516,096 bits per column
    let r0 = gen_raw_column_bitmap(RAW_WORDS, 0, 0x1111_2222_3333_4444);
    let r1 = gen_raw_column_bitmap(RAW_WORDS, 1, 0x5555_6666_7777_8888);
    let r2 = gen_raw_column_bitmap(RAW_WORDS, 2, 0x9999_aaaa_bbbb_cccc);
    let r3 = gen_raw_column_bitmap(RAW_WORDS, 3, 0xdddd_eeee_ffff_0000);

    let b0 = WahBitmap::from_raw_63bit_words(&r0);
    let b1 = WahBitmap::from_raw_63bit_words(&r1);
    let b2 = WahBitmap::from_raw_63bit_words(&r2);
    let b3 = WahBitmap::from_raw_63bit_words(&r3);
    let b4 = gen_sorted_id_bitmap(RAW_WORDS as u64, 0x243f_6a88_85a3_08d3);

    // Verify lossless decode on b0..b3
    assert!(b0.decode_raw() == r0);
    assert!(b1.decode_raw() == r1);
    assert!(b2.decode_raw() == r2);
    assert!(b3.decode_raw() == r3);

    let pairs: [(&WahBitmap, &WahBitmap, i32); 5] = [
        (&b0, &b1, 0), // AND
        (&b0, &b2, 1), // OR
        (&b1, &b3, 2), // XOR
        (&b2, &b4, 0), // AND
        (&b3, &b4, 1), // OR
    ];

    let mut out_buf: Vec<u64> = vec![0u64; RAW_WORDS + 64];
    let mut crc = Crc32::new();
    let mut acc = 14695981039346656037u64;

    for (idx, (lhs, rhs, op)) in pairs.iter().enumerate() {
        let off_a: i64 = 0;
        let off_a_clone: i64 = 65536;
        let off_b: i64 = 131072;
        let off_out: i64 = 196608;

        let out_words = unsafe {
            wah64_upload(lhs.words.as_ptr(), lhs.words.len() as u32, off_a);
            wah64_clone_stream(off_a_clone, off_a, lhs.words.len() as u32);
            wah64_upload(rhs.words.as_ptr(), rhs.words.len() as u32, off_b);
            wah64_tail_binop(
                off_a_clone,
                lhs.words.len() as u32,
                off_b,
                rhs.words.len() as u32,
                off_out,
                *op,
            ) as usize
        };

        unsafe {
            wah64_download(off_out, out_words as u32, out_buf.as_mut_ptr());
        }

        let wat_res = WahBitmap {
            words: out_buf[..out_words].to_vec(),
            raw_word_count: RAW_WORDS as u64,
        };

        let rust_res = match *op {
            0 => lhs.compressed_and(rhs),
            1 => lhs.compressed_or(rhs),
            _ => lhs.compressed_xor(rhs),
        };
        assert_eq!(wat_res.words, rust_res.words);

        // Verify exact bitwise equivalence against uncompressed 63-bit words
        let dec_l = lhs.decode_raw();
        let dec_r = rhs.decode_raw();
        let dec_out = wat_res.decode_raw();
        assert_eq!(dec_out.len(), RAW_WORDS);
        for w in 0..RAW_WORDS {
            let expected = match *op {
                0 => dec_l[w] & dec_r[w],
                1 => dec_l[w] | dec_r[w],
                _ => dec_l[w] ^ dec_r[w],
            };
            assert_eq!(dec_out[w], expected);
        }

        let hist = wat_res.histogram();
        let byte_slice = unsafe {
            core::slice::from_raw_parts(
                wat_res.words.as_ptr() as *const u8,
                wat_res.words.len() * 8,
            )
        };
        crc.update(byte_slice);
        let h3 = xxh3_64(byte_slice);
        let h64 = xxh64(byte_slice, idx as u64);
        acc ^= wat_res.popcount()
            .wrapping_add((wat_res.words.len() as u64) << 20)
            .wrapping_add(h3)
            .wrapping_add(h64)
            .wrapping_add(((hist[0] as u64) << 32) ^ (hist[1] as u64) ^ (hist[2] as u64));
        acc = acc.wrapping_mul(1099511628211);
    }

    acc ^ (crc.finalize() as u64)
}
