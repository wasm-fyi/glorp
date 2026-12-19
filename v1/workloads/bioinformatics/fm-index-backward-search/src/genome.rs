use alloc::vec;
use alloc::vec::Vec;

#[inline]
fn next_rng(s: &mut u64) -> u32 {
    *s = s.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
    (*s >> 32) as u32
}

/// Generates a 16,384 bp synthetic bacterial chromosome terminated with `$`
/// including rRNA operon repeats, IS-elements, and GC-skewed coding tracts.
pub fn generate_bacterial_chromosome(seed: u64, total_len: usize) -> Vec<u8> {
    let mut seq = vec![b'A'; total_len];
    let n = total_len - 1;
    let mut rng = seed;
    let bases = [b'A', b'C', b'G', b'T'];

    for i in 0..n {
        let r = next_rng(&mut rng);
        // Leading/lagging strand GC-skew simulation
        let gc_bias = if i < n / 2 { 54 } else { 48 };
        let pct = r % 100;
        seq[i] = if pct < gc_bias / 2 {
            b'G'
        } else if pct < gc_bias {
            b'C'
        } else if (r & 1) == 0 {
            b'A'
        } else {
            b'T'
        };
    }

    // Plant 4 identical copies of a 16S rRNA-like 180bp operon segment
    let mut rrna = [0u8; 180];
    for b in rrna.iter_mut() {
        *b = bases[(next_rng(&mut rng) & 3) as usize];
    }
    for &off in &[640usize, 3840, 9120, 13600] {
        if off + rrna.len() < n {
            seq[off..off + rrna.len()].copy_from_slice(&rrna);
        }
    }

    // Plant 7 copies of a shorter 48bp IS insertion sequence with occasional 1-SNP variants
    let mut is_elem = [0u8; 48];
    for b in is_elem.iter_mut() {
        *b = bases[(next_rng(&mut rng) & 3) as usize];
    }
    for k in 0..7 {
        let off = 1400 + k * 2100;
        if off + is_elem.len() < n {
            seq[off..off + is_elem.len()].copy_from_slice(&is_elem);
            if k % 3 == 1 {
                // Single SNP variant on copy 1 and 4
                seq[off + 23] = if seq[off + 23] == b'A' { b'G' } else { b'A' };
            }
        }
    }

    seq[n] = b'$';
    seq
}
