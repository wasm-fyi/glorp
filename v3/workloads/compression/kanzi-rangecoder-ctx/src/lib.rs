mod ctx_tree;
mod rangecoder;

use crc32fast::Hasher as Crc32Hasher;
use rangecoder::{decode_bytes, encode_bytes};
use xxhash_rust::xxh3::xxh3_64;
use xxhash_rust::xxh64::xxh64;

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

fn gen_english_like_corpus(len: usize, seed: u64) -> Vec<u8> {
    let mut rng = seed;
    let tokens: &[&[u8]] = &[
        b"the ", b"compression ", b"entropy ", b"probability ", b"context ",
        b"range ", b"adaptive ", b"decoder ", b"encoder ", b"stream ",
        b"model ", b"bit ", b"tree ", b"block ", b"rate ", b"decay ",
        b"and ", b"with ", b"fast ", b"path ", b"\n",
    ];
    let mut out = Vec::with_capacity(len);
    while out.len() < len {
        let r = splitmix64(&mut rng) as usize;
        let tok = tokens[r % tokens.len()];
        let take = tok.len().min(len - out.len());
        out.extend_from_slice(&tok[..take]);
    }
    out
}

fn gen_structured_telemetry(records: usize, seed: u64) -> Vec<u8> {
    let mut rng = seed;
    let mut out = Vec::with_capacity(records * 32);
    for i in 0..records {
        let r = splitmix64(&mut rng);
        out.push(0xAA);
        out.push(0x55);
        out.push((i & 0x0F) as u8);
        out.push(((r >> 4) & 0x07) as u8);
        // Low-entropy quantized sensor deltas
        let base = ((i * 3) & 0x3F) as u8;
        for j in 0..12u8 {
            let delta = ((r >> (j * 2)) & 0x03) as u8;
            out.push(base.wrapping_add(delta));
        }
        // Repeated header signature
        out.extend_from_slice(b"SYS_OK;");
    }
    out
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut checksum: u64 = 0xcbf29ce484222325;

    let c1 = gen_english_like_corpus(3600, 0xCA02_2026_0001_0001);
    let c2 = gen_structured_telemetry(160, 0xCA02_2026_0002_0002);

    for (idx, corpus) in [c1, c2].iter().enumerate() {
        let compressed = encode_bytes(corpus);
        if compressed.len() >= corpus.len() {
            return 0xDEAD_0001u64 ^ (idx as u64);
        }
        let decoded = decode_bytes(&compressed, corpus.len());
        if decoded.as_slice() != corpus.as_slice() {
            return 0xDEAD_0002u64 ^ (idx as u64);
        }

        let mut crc = Crc32Hasher::new();
        crc.update(&decoded);
        let c32 = crc.finalize() as u64;
        let h_comp = xxh3_64(&compressed);
        let h_dec = xxh64(&decoded, 0x9E37_79B9_7F4A_7C15);

        checksum = (checksum ^ h_comp ^ (c32 << 32) ^ h_dec ^ (compressed.len() as u64))
            .wrapping_mul(1099511628211);
    }

    checksum
}
