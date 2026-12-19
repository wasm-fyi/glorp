//! Deterministic multi-haplotype pangenome panel & sequencing read synthesizer.
//! Alphabet encoding:
//!   0 = '$' (unique terminal sentinel at end of concatenated pangenome)
//!   1 = '#' (inter-haplotype separator)
//!   2 = 'A', 3 = 'C', 4 = 'G', 5 = 'T'

use smallvec::SmallVec;

pub const ALPHABET_SIZE: usize = 6;
pub const SYM_SENTINEL: u8 = 0;
pub const SYM_SEP: u8 = 1;

pub struct Rng64 {
    state: u64,
}

impl Rng64 {
    #[inline]
    pub fn new(seed: u64) -> Self {
        Self { state: seed }
    }

    #[inline]
    pub fn next_u64(&mut self) -> u64 {
        let mut z = self.state.wrapping_add(0x9e3779b97f4a7c15);
        self.state = z;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }

    #[inline]
    pub fn next_usize(&mut self, bound: usize) -> usize {
        (self.next_u64() as usize) % bound
    }
}

pub struct PangenomePanel {
    /// Concatenated haplotypes separated by SYM_SEP and terminated by SYM_SENTINEL.
    pub text: Vec<u8>,
    /// Start offset of each haplotype inside `text`.
    pub hap_starts: Vec<u32>,
    /// Length (excluding separator) of each haplotype.
    pub hap_lens: Vec<u32>,
}

impl PangenomePanel {
    /// Map a global suffix-array coordinate back to `(haplotype_id, local_offset)`.
    pub fn map_sa_coord(&self, sa_pos: u32) -> (u16, u32) {
        let mut lo = 0usize;
        let mut hi = self.hap_starts.len();
        while lo + 1 < hi {
            let mid = lo + ((hi - lo) >> 1);
            if self.hap_starts[mid] <= sa_pos {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        (lo as u16, sa_pos - self.hap_starts[lo])
    }
}

#[inline]
fn rc_base(b: u8) -> u8 {
    match b {
        2 => 5, // A <-> T
        3 => 4, // C <-> G
        4 => 3,
        5 => 2,
        other => other,
    }
}

/// Generate a realistic 16-haplotype pangenome derived from a structured ancestral
/// chromosome with tandem repeats, microsatellites, population SNPs, short indels,
/// gene-conversion tracts, and a polymorphic structural inversion.
pub fn generate_pangenome(num_haplotypes: usize, base_len: usize) -> PangenomePanel {
    let mut rng = Rng64::new(0xB10F_A57A_7019_C0DE);

    // 1. Build ancestral chromosome with GC-content variation + tandem repeat blocks
    let mut ancestor = Vec::with_capacity(base_len);
    for i in 0..base_len {
        let region = (i / 256) & 3;
        let r = rng.next_u64() % 100;
        let base = match region {
            0 => {
                // GC-rich promoter-like island (~62% GC)
                if r < 19 { 2 } else if r < 50 { 3 } else if r < 81 { 4 } else { 5 }
            }
            1 => {
                // AT-rich intergenic tract (~60% AT)
                if r < 30 { 2 } else if r < 50 { 3 } else if r < 70 { 4 } else { 5 }
            }
            _ => {
                // Balanced coding region
                2 + ((r % 4) as u8)
            }
        };
        ancestor.push(base);
    }

    // Plant realistic biological tandem repeat & duplicated motif blocks
    let motif1: [u8; 18] = [2, 3, 4, 5, 2, 2, 4, 3, 5, 5, 4, 2, 3, 3, 5, 4, 2, 5];
    for rep in 0..6 {
        let pos = 300 + rep * 18;
        if pos + 18 <= ancestor.len() {
            ancestor[pos..pos + 18].copy_from_slice(&motif1);
        }
    }
    // Segmental duplication (120 bp copied from 520..640 to 1320..1440)
    if base_len >= 1500 {
        let dup: Vec<u8> = ancestor[520..640].to_vec();
        ancestor[1320..1440].copy_from_slice(&dup);
    }

    // 2. Pre-generate shared segregating polymorphic sites (population allele frequencies)
    let mut seg_sites: SmallVec<[(usize, u8, u64); 96]> = SmallVec::new();
    for _ in 0..72 {
        let pos = 24 + rng.next_usize(base_len - 48);
        let alt = 2 + (((ancestor[pos] - 2) + 1 + (rng.next_usize(3) as u8)) % 4);
        // Bitmask of which haplotypes carry this segregating allele
        let carrier_mask = rng.next_u64() & ((1u64 << num_haplotypes) - 1);
        seg_sites.push((pos, alt, carrier_mask));
    }

    // 3. Construct haplotypes with shared SNPs, rare private mutations, indels, and an inversion
    let mut text = Vec::with_capacity(num_haplotypes * (base_len + 32));
    let mut hap_starts = Vec::with_capacity(num_haplotypes);
    let mut hap_lens = Vec::with_capacity(num_haplotypes);

    for h in 0..num_haplotypes {
        let mut seq = ancestor.clone();

        // Apply population segregating SNPs
        for &(pos, alt, mask) in &seg_sites {
            if ((mask >> h) & 1) != 0 {
                seq[pos] = alt;
            }
        }

        // Apply polymorphic 96 bp structural inversion in haplotypes 5, 9, 13
        if h == 5 || h == 9 || h == 13 {
            let inv_start = 880;
            let inv_end = 976;
            if inv_end <= seq.len() {
                let mut rev = Vec::with_capacity(inv_end - inv_start);
                for &b in seq[inv_start..inv_end].iter().rev() {
                    rev.push(rc_base(b));
                }
                seq[inv_start..inv_end].copy_from_slice(&rev);
            }
        }

        // Apply 2-4 private SNPs per haplotype
        let n_private = 2 + (h % 3);
        for _ in 0..n_private {
            let pos = 16 + rng.next_usize(seq.len() - 32);
            seq[pos] = 2 + (((seq[pos] - 2) + 1 + (rng.next_usize(3) as u8)) % 4);
        }

        // Apply small indel (3-7 bp deletion or insertion) in half of haplotypes
        if (h & 1) == 1 && seq.len() > 1200 {
            let indel_pos = 1040 + (h * 29) % 240;
            if (h & 2) == 0 {
                // Short deletion (4 bp)
                seq.drain(indel_pos..indel_pos + 4);
            } else {
                // Short insertion (5 bp)
                let ins = [
                    2 + (rng.next_usize(4) as u8),
                    2 + (rng.next_usize(4) as u8),
                    2 + (rng.next_usize(4) as u8),
                    2 + (rng.next_usize(4) as u8),
                    2 + (rng.next_usize(4) as u8),
                ];
                for (k, &b) in ins.iter().enumerate() {
                    seq.insert(indel_pos + k, b);
                }
            }
        }

        hap_starts.push(text.len() as u32);
        hap_lens.push(seq.len() as u32);
        text.extend_from_slice(&seq);
        text.push(SYM_SEP);
    }

    // Replace final separator with unique global sentinel '$' (0)
    if let Some(last) = text.last_mut() {
        *last = SYM_SENTINEL;
    }

    PangenomePanel {
        text,
        hap_starts,
        hap_lens,
    }
}

/// Generate a batch of sequencing reads derived from the pangenome panel, including
/// single-haplotype reads with sequencing errors and recombinant chimeric reads
/// spanning two haplotypes (ideal stress test for MEM finding across haplotypes).
pub fn generate_queries(panel: &PangenomePanel, num_queries: usize) -> Vec<Vec<u8>> {
    let mut rng = Rng64::new(0x5EED_9EA0_4321_ABCD);
    let n_haps = panel.hap_starts.len();
    let mut queries = Vec::with_capacity(num_queries);

    for q in 0..num_queries {
        let h1 = q % n_haps;
        let h1_start = panel.hap_starts[h1] as usize;
        let h1_len = panel.hap_lens[h1] as usize;
        let read_len = 150 + (q % 5) * 28;
        let max_off = h1_len.saturating_sub(read_len + 8);
        let off = 4 + rng.next_usize(max_off.max(1));

        let mut read = Vec::with_capacity(read_len);
        if q % 3 == 0 {
            // Recombinant read: first half from haplotype h1, second half from h2
            let h2 = (h1 + 5) % n_haps;
            let h2_start = panel.hap_starts[h2] as usize;
            let h2_len = panel.hap_lens[h2] as usize;
            let mid = read_len / 2;
            read.extend_from_slice(&panel.text[h1_start + off..h1_start + off + mid]);
            let off2 = (off + mid).min(h2_len - (read_len - mid));
            read.extend_from_slice(&panel.text[h2_start + off2..h2_start + off2 + (read_len - mid)]);
        } else {
            read.extend_from_slice(&panel.text[h1_start + off..h1_start + off + read_len]);
        }

        // Introduce 2-4 realistic sequencing substitution errors & occasional 1 bp indel
        let n_err = 2 + (q % 3);
        for e in 0..n_err {
            let epos = 12 + ((e * 47 + rng.next_usize(37)) % (read.len() - 24));
            read[epos] = 2 + (((read[epos] - 2) + 1 + (rng.next_usize(3) as u8)) % 4);
        }
        if q % 4 == 1 && read.len() > 80 {
            let ipos = read.len() / 2 + 7;
            read.remove(ipos);
        }

        queries.push(read);
    }

    queries
}
