use crate::genetic_code::{canonical_codon_for_aa, idx_to_base};

#[inline]
pub fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

pub struct CdsLocus {
    pub ref_dna: Vec<u8>,
    pub reads: Vec<Vec<u8>>,
}

pub fn build_pseudogene_corpus() -> Vec<CdsLocus> {
    let mut rng = 0x5EED_C0D0_4A11_7711u64;
    let codon_counts = [160usize, 180, 145, 190];
    let mut loci = Vec::with_capacity(codon_counts.len());

    for (locus_idx, &n_codons) in codon_counts.iter().enumerate() {
        let mut ref_dna = Vec::with_capacity(n_codons * 3);
        for c in 0..n_codons {
            let aa = if c == 0 {
                12 // M start
            } else {
                (splitmix64(&mut rng) % 20) as u8
            };
            let var = (splitmix64(&mut rng) & 3) as usize;
            let tri = canonical_codon_for_aa(aa, var);
            ref_dna.extend_from_slice(&tri);
        }

        let mut reads = Vec::with_capacity(6);
        for r_idx in 0..6usize {
            let mut qry = Vec::with_capacity(ref_dna.len() + 12);
            // Leading reading-frame phase shift (0, 1, or 2 extra bases)
            let phase_prefix = (r_idx + locus_idx) % 3;
            for _ in 0..phase_prefix {
                qry.push(idx_to_base((splitmix64(&mut rng) & 3) as usize));
            }

            let mut i = 0usize;
            while i < ref_dna.len() {
                let roll = (splitmix64(&mut rng) % 1000) as u32;
                if i > 18 && i + 18 < ref_dna.len() && roll < 14 {
                    // Plant 1bp deletion (skip 1 base)
                    i += 1;
                    continue;
                } else if i > 18 && i + 18 < ref_dna.len() && roll < 22 {
                    // Plant 1bp insertion
                    qry.push(idx_to_base((splitmix64(&mut rng) & 3) as usize));
                } else if i > 24 && i + 24 < ref_dna.len() && roll < 27 {
                    // Plant 2bp deletion
                    i += 2;
                    continue;
                } else if i > 24 && i + 24 < ref_dna.len() && roll < 31 {
                    // Plant 2bp insertion
                    qry.push(idx_to_base((splitmix64(&mut rng) & 3) as usize));
                    qry.push(idx_to_base((splitmix64(&mut rng) & 3) as usize));
                } else if i % 3 == 0 && i > 15 && i + 15 < ref_dna.len() && roll < 38 {
                    // Full 3bp codon deletion
                    i += 3;
                    continue;
                }

                let b = ref_dna[i];
                let sub = (splitmix64(&mut rng) % 100) as u32;
                if sub < 4 {
                    let mut nb = idx_to_base((splitmix64(&mut rng) & 3) as usize);
                    if nb == b {
                        nb = idx_to_base(((splitmix64(&mut rng) + 1) & 3) as usize);
                    }
                    qry.push(nb);
                } else {
                    qry.push(b);
                }
                i += 1;
            }
            reads.push(qry);
        }

        loci.push(CdsLocus { ref_dna, reads });
    }

    loci
}
