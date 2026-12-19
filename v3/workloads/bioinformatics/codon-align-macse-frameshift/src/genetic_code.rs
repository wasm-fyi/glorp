/// NCBI Standard Genetic Code (Table 1) and nucleotide encoding.
/// Base indices: A=0, C=1, G=2, T=3, N/other=4.
/// Amino acids:
/// 0:A, 1:R, 2:N, 3:D, 4:C, 5:Q, 6:E, 7:G, 8:H, 9:I,
/// 10:L, 11:K, 12:M, 13:F, 14:P, 15:S, 16:T, 17:W, 18:Y, 19:V, 20:*(stop), 21:X(ambig)

pub const AA_STOP: u8 = 20;
pub const AA_X: u8 = 21;

#[inline]
pub fn base_to_idx(b: u8) -> usize {
    match b {
        b'A' | b'a' => 0,
        b'C' | b'c' => 1,
        b'G' | b'g' => 2,
        b'T' | b't' | b'U' | b'u' => 3,
        _ => 4,
    }
}

#[inline]
pub fn idx_to_base(idx: usize) -> u8 {
    match idx & 3 {
        0 => b'A',
        1 => b'C',
        2 => b'G',
        _ => b'T',
    }
}

// 64 codons indexed by (b0 * 16 + b1 * 4 + b2) where A=0, C=1, G=2, T=3
// Standard Genetic Code Table 1:
// AAA:K AAC:N AAG:K AAT:N | ACA:T ACC:T ACG:T ACT:T | AGA:R AGC:S AGG:R AGT:S | ATA:I ATC:I ATG:M ATT:I
// CAA:Q CAC:H CAG:Q CAT:H | CCA:P CCC:P CCG:P CCT:P | CGA:R CGC:R CGG:R CGT:R | CTA:L CTC:L CTG:L CTT:L
// GAA:E GAC:D GAG:E GAT:D | GCA:A GCC:A GCG:A GCT:A | GGA:G GGC:G GGG:G GGT:G | GTA:V GTC:V GTG:V GTT:V
// TAA:* TAC:Y TAG:* TAT:Y | TCA:S TCC:S TCG:S TCT:S | TGA:* TGC:C TGG:W TGT:C | TTA:L TTC:F TTG:L TTT:F
const CODON_TABLE: [u8; 64] = [
    11, 2, 11, 2, 16, 16, 16, 16, 1, 15, 1, 15, 9, 9, 12, 9,
    5, 8, 5, 8, 14, 14, 14, 14, 1, 1, 1, 1, 10, 10, 10, 10,
    6, 3, 6, 3, 0, 0, 0, 0, 7, 7, 7, 7, 19, 19, 19, 19,
    20, 18, 20, 18, 15, 15, 15, 15, 20, 4, 17, 4, 10, 13, 10, 13,
];

#[inline]
pub fn translate_codon(b0: u8, b1: u8, b2: u8) -> u8 {
    let i0 = base_to_idx(b0);
    let i1 = base_to_idx(b1);
    let i2 = base_to_idx(b2);
    if i0 < 4 && i1 < 4 && i2 < 4 {
        CODON_TABLE[(i0 << 4) | (i1 << 2) | i2]
    } else {
        AA_X
    }
}

#[inline]
pub fn translate_codon_idx(i0: usize, i1: usize, i2: usize) -> u8 {
    if i0 < 4 && i1 < 4 && i2 < 4 {
        CODON_TABLE[(i0 << 4) | (i1 << 2) | i2]
    } else {
        AA_X
    }
}

/// Canonical sense codon for a given amino acid (used when synthesizing reference CDS).
pub fn canonical_codon_for_aa(aa: u8, variant: usize) -> [u8; 3] {
    let mut found = [b'G', b'C', b'A'];
    let mut hits = 0usize;
    for c in 0..64 {
        if CODON_TABLE[c] == aa {
            if hits == 0 {
                found = [idx_to_base(c >> 4), idx_to_base((c >> 2) & 3), idx_to_base(c & 3)];
            }
            if hits == (variant % 4) {
                return [idx_to_base(c >> 4), idx_to_base((c >> 2) & 3), idx_to_base(c & 3)];
            }
            hits += 1;
        }
    }
    found
}
