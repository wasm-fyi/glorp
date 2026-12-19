// Standard Genetic Code (NCBI Table 1) over 2-bit base encoding:
// A = 0, C = 1, G = 2, T = 3; codonIdx = (b0 << 4) | (b1 << 2) | b2 (0..63).
// Amino Acid IDs:
//  0:Phe(2)  1:Leu(6)  2:Ile(3)  3:Met(1)  4:Val(4)
//  5:Ser(6)  6:Pro(4)  7:Thr(4)  8:Ala(4)  9:Tyr(2)
// 10:His(2) 11:Gln(2) 12:Asn(2) 13:Lys(2) 14:Asp(2)
// 15:Glu(2) 16:Cys(2) 17:Trp(1) 18:Arg(6) 19:Gly(4)
// 20:Stop(3)

export const NUM_CODONS: i32 = 64;
export const NUM_AA: i32 = 20;
export const AA_STOP: u8 = 20;

// Maps codonIdx 0..63 -> amino acid ID 0..20
export const CODON_TO_AA: usize = memory.data<u8>([
  // 0..15: AA* (AAA, AAC, AAG, AAT, ACA, ACC, ACG, ACT, AGA, AGC, AGG, AGT, ATA, ATC, ATG, ATT)
  13, 12, 13, 12,  7,  7,  7,  7, 18,  5, 18,  5,  2,  2,  3,  2,
  // 16..31: CA*..CT*
  11, 10, 11, 10,  6,  6,  6,  6, 18, 18, 18, 18,  1,  1,  1,  1,
  // 32..47: GA*..GT*
  15, 14, 15, 14,  8,  8,  8,  8, 19, 19, 19, 19,  4,  4,  4,  4,
  // 48..63: TA*..TT* (TAA=48 Stop, TAC=49 Tyr, TAG=50 Stop, TAT=51 Tyr, TGA=56 Stop, TGG=58 Trp)
  20,  9, 20,  9,  5,  5,  5,  5, 20, 16, 17, 16,  1,  0,  1,  0
]);

// Synonymous family degeneracy for AA 0..19 (Stop=20 is excluded)
export const AA_DEGENERACY: usize = memory.data<u8>([
  2, 6, 3, 1, 4,
  6, 4, 4, 4, 2,
  2, 2, 2, 2, 2,
  2, 2, 1, 6, 4
]);

@inline
export function getCodonAA(codon: i32): i32 {
  return <i32>load<u8>(CODON_TO_AA + <usize>codon);
}

@inline
export function getAADegeneracy(aa: i32): i32 {
  return <i32>load<u8>(AA_DEGENERACY + <usize>aa);
}
