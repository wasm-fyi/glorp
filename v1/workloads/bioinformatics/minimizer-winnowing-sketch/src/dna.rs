use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

#[inline]
pub fn base_to_2bit(b: u8) -> u8 {
    match b {
        b'A' | b'a' => 0,
        b'C' | b'c' => 1,
        b'G' | b'g' => 2,
        b'T' | b't' => 3,
        _ => 4,
    }
}

/// Invertible 64-bit Thomas Wang / minimap2 integer hash over 2k-bit k-mer code.
#[inline]
pub fn hash64_kmer(mut key: u64, mask: u64) -> u64 {
    key = (!key).wrapping_add(key << 21) & mask;
    key = key ^ (key >> 24);
    key = (key.wrapping_add(key << 3)).wrapping_add(key << 8) & mask;
    key = key ^ (key >> 14);
    key = (key.wrapping_add(key << 2)).wrapping_add(key << 4) & mask;
    key = key ^ (key >> 28);
    key = key.wrapping_add(key << 31) & mask;
    key
}

/// Generates a deterministic DNA reference sequence with tandem repeats and GC skew.
pub fn generate_reference_dna(buf: &mut [u8], seed: u64) {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let bases = [b'A', b'C', b'G', b'T'];
    let mut i = 0;
    while i < buf.len() {
        let r = rng.next_u32();
        // Inject occasional tandem repeat blocks to stress winnowing tie-breaking
        if (r & 0xFF) < 8 && i + 24 < buf.len() {
            let motif_len = 3 + ((r >> 8) & 3) as usize;
            for j in 0..motif_len {
                let m = rng.next_u32() as usize;
                buf[i + j] = bases[m & 3];
            }
            for rep in motif_len..24 {
                buf[i + rep] = buf[i + (rep % motif_len)];
            }
            i += 24;
        } else {
            buf[i] = bases[(r as usize) & 3];
            i += 1;
        }
    }
}

/// Simulates a noisy long read from `ref_seq` with SNPs and small 1bp indels.
pub fn mutate_read(ref_seq: &[u8], out_read: &mut [u8], start: usize, seed: u64) -> usize {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let bases = [b'A', b'C', b'G', b'T'];
    let mut ri = start;
    let mut wi = 0;
    while wi < out_read.len() && ri < ref_seq.len() {
        let p = rng.next_u32() % 1000;
        if p < 18 {
            // SNP (~1.8%)
            let alt = (base_to_2bit(ref_seq[ri]) + 1 + ((rng.next_u32() % 3) as u8)) & 3;
            out_read[wi] = bases[alt as usize];
            wi += 1;
            ri += 1;
        } else if p < 23 {
            // 1bp insertion (~0.5%)
            out_read[wi] = bases[(rng.next_u32() as usize) & 3];
            wi += 1;
        } else if p < 27 {
            // 1bp deletion (~0.4%)
            ri += 1;
        } else {
            out_read[wi] = ref_seq[ri];
            wi += 1;
            ri += 1;
        }
    }
    wi
}
