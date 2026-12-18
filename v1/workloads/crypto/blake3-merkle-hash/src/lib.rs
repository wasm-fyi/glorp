#![no_std]

mod merkle;
mod vectors;

use core::panic::PanicInfo;
use merkle::{
    words_from_le_bytes_32, MerkleBuilder, CHUNK_LEN, IV, KEYED_HASH, MAX_CHUNKS,
};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn fill_bytes(buf: &mut [u8], rng: &mut u64) {
    let mut w = 0u64;
    let mut i = 0usize;
    while i < buf.len() {
        if (i & 7) == 0 {
            w = splitmix64(rng);
        }
        buf[i] = (w & 0xff) as u8;
        w >>= 8;
        i += 1;
    }
}

#[inline(always)]
fn fnv1a_bytes(mut h: u64, data: &[u8]) -> u64 {
    let mut i = 0usize;
    while i < data.len() {
        h ^= data[i] as u64;
        h = h.wrapping_mul(1099511628211);
        i += 1;
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !vectors::verify_official_vectors() {
        return 0xDEAD_B1A3_0000_0001;
    }

    let mut rng: u64 = 0xB1A3_3E4C_1E78_2026;
    let mut stream_buf = [0u8; MAX_CHUNKS * CHUNK_LEN]; // 64 KiB multi-chunk buffer
    let mut hash: u64 = 14695981039346656037;
    let mut checks: u64 = 0;

    // Stream sizes spanning 1..64 chunks, including partial chunks and non-power-of-two trees
    const STREAM_SIZES: [usize; 10] = [
        1025,
        2048,
        3500,
        4096,
        7 * 1024 + 333,
        13 * 1024 + 17,
        16 * 1024,
        31 * 1024 + 511,
        49 * 1024 + 77,
        64 * 1024,
    ];

    let mut key = [0u8; 32];
    let unkeyed_builder = MerkleBuilder::new(IV, 0);

    let mut idx = 0usize;
    while idx < STREAM_SIZES.len() {
        let len = STREAM_SIZES[idx];
        let stream = &mut stream_buf[..len];
        fill_bytes(stream, &mut rng);
        fill_bytes(&mut key, &mut rng);

        // 1. Streaming blake3::Hasher (chunked updates) vs explicit 1KB MerkleBuilder
        let mut hasher = blake3::Hasher::new();
        let mut off = 0usize;
        let step = 389; // intentionally unaligned wrt 64B blocks and 1024B chunks
        while off < len {
            let end = (off + step).min(len);
            hasher.update(&stream[off..end]);
            off = end;
        }
        let crate_hash = hasher.finalize();
        let (merkle_root, root_node) = unkeyed_builder.root_from_stream(stream);
        if crate_hash.as_bytes() != &merkle_root {
            return 0xDEAD_B1A3_0000_0002;
        }
        checks += 1;

        // 2. XOF seek & arbitrary-length output verification (crate OutputReader vs root_node)
        let mut xof_a = [0u8; 192];
        let mut xof_b = [0u8; 192];
        let mut reader = hasher.finalize_xof();
        reader.set_position(128);
        reader.fill(&mut xof_a);
        root_node.xof_fill(2, &mut xof_b);
        if xof_a != xof_b {
            return 0xDEAD_B1A3_0000_0003;
        }
        checks += 1;

        // 3. Merkle inclusion proof generation & verification for sampled 1KB chunks
        let n_chunks = (len + CHUNK_LEN - 1) / CHUNK_LEN;
        let probe_chunks = [0usize, n_chunks / 3, (n_chunks * 2) / 3, n_chunks - 1];
        let mut p_idx = 0usize;
        while p_idx < probe_chunks.len() {
            let c_idx = probe_chunks[p_idx];
            let c_start = c_idx * CHUNK_LEN;
            let c_end = (c_start + CHUNK_LEN).min(len);
            let proof = match unkeyed_builder.build_proof_for_chunk(stream, c_idx) {
                Some(p) => p,
                None => return 0xDEAD_B1A3_0000_0004,
            };
            if !unkeyed_builder.verify_proof(c_idx, &stream[c_start..c_end], &proof, &merkle_root) {
                return 0xDEAD_B1A3_0000_0005;
            }
            // Tamper check: 1-bit flip in chunk must fail inclusion verification
            let mut tampered = [0u8; CHUNK_LEN];
            let c_len = c_end - c_start;
            tampered[..c_len].copy_from_slice(&stream[c_start..c_end]);
            tampered[c_len / 2] ^= 0x01;
            if unkeyed_builder.verify_proof(c_idx, &tampered[..c_len], &proof, &merkle_root) {
                return 0xDEAD_B1A3_0000_0006;
            }
            checks += 1;
            p_idx += 1;
        }

        // 4. Keyed BLAKE3 MAC cross-check (blake3::keyed_hash vs keyed MerkleBuilder)
        let keyed_crate = blake3::keyed_hash(&key, stream);
        let keyed_builder = MerkleBuilder::new(words_from_le_bytes_32(&key), KEYED_HASH);
        let (keyed_root, _) = keyed_builder.root_from_stream(stream);
        if keyed_crate.as_bytes() != &keyed_root {
            return 0xDEAD_B1A3_0000_0007;
        }
        checks += 1;

        // 5. Key derivation mode
        let derived = blake3::derive_key("glorp v1 blake3 session key", &keyed_root);

        hash = fnv1a_bytes(hash, &merkle_root);
        hash = fnv1a_bytes(hash, &xof_a);
        hash = fnv1a_bytes(hash, &keyed_root);
        hash = fnv1a_bytes(hash, &derived);

        idx += 1;
    }

    hash ^ (checks << 32)
}
