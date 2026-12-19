///|
/// Gene-variant allele graph & mutation-position SNP verifier.
pub struct SnpMutation {
  codon_pos : Int
  nt_offset : Int
  mut_codon : FixedArray[Byte]
  wt_codon : FixedArray[Byte]
  weight : Int
}

///|
pub struct AlleleDef {
  id : Int
  family_id : Int
  name : String
  seq : FixedArray[Byte]
  snps : Array[SnpMutation]
  drug_class_code : Int
}

///|
pub struct VariantEdge {
  from_allele : Int
  to_allele : Int
  snp : SnpMutation
}

///|
pub struct AlleleGraph {
  alleles : Array[AlleleDef]
  edges : Array[VariantEdge]
  family_lens : FixedArray[Int]
}

///|
fn codon_bytes(a : Byte, b : Byte, c : Byte) -> FixedArray[Byte] {
  let arr = FixedArray::make(3, b'A')
  arr[0] = a
  arr[1] = b
  arr[2] = c
  arr
}

///|
fn synth_scaffold(len : Int, seed : UInt64) -> FixedArray[Byte] {
  let seq = FixedArray::make(len, b'A')
  let mut s = seed
  for i = 0; i < len; i = i + 1 {
    s = s ^ (s << 13)
    s = s ^ (s >> 7)
    s = s ^ (s << 17)
    seq[i] = idx_to_base((s & 3UL).to_int())
  }
  // Enforce start codon ATG and stop codon TAA
  seq[0] = b'A'
  seq[1] = b'T'
  seq[2] = b'G'
  seq[len - 3] = b'T'
  seq[len - 2] = b'A'
  seq[len - 1] = b'A'
  seq
}

///|
fn clone_with_snps(
  base : FixedArray[Byte],
  snps : Array[SnpMutation],
) -> FixedArray[Byte] {
  let len = base.length()
  let out = FixedArray::make(len, b'A')
  for i = 0; i < len; i = i + 1 {
    out[i] = base[i]
  }
  for s_idx = 0; s_idx < snps.length(); s_idx = s_idx + 1 {
    let snp = snps[s_idx]
    let off = snp.nt_offset
    out[off] = snp.mut_codon[0]
    out[off + 1] = snp.mut_codon[1]
    out[off + 2] = snp.mut_codon[2]
  }
  out
}

///|
fn make_snp(
  base_seq : FixedArray[Byte],
  codon_pos : Int,
  m0 : Byte,
  m1 : Byte,
  m2 : Byte,
  weight : Int,
) -> SnpMutation {
  let off = codon_pos * 3
  // Force WT codon to differ from mutant codon cleanly
  let w0 = if m0 == b'G' { b'A' } else { b'G' }
  let w1 = if m1 == b'A' { b'C' } else { b'A' }
  let w2 = base_seq[off + 2]
  base_seq[off] = w0
  base_seq[off + 1] = w1
  base_seq[off + 2] = w2
  {
    codon_pos,
    nt_offset: off,
    mut_codon: codon_bytes(m0, m1, m2),
    wt_codon: codon_bytes(w0, w1, w2),
    weight,
  }
}

///|
pub fn build_amr_graph() -> AlleleGraph {
  let alleles : Array[AlleleDef] = []
  let edges : Array[VariantEdge] = []
  let family_lens = FixedArray::make(4, 0)

  // Family 0: blaTEM (861 bp)
  let tem_len = 861
  family_lens[0] = tem_len
  let tem_wt = synth_scaffold(tem_len, 0xA11E1E01_9E3779B9UL)
  let tem_e104k = make_snp(tem_wt, 104, b'A', b'A', b'G', 12)
  let tem_r164s = make_snp(tem_wt, 164, b'A', b'G', b'T', 12)
  let tem_m182t = make_snp(tem_wt, 182, b'A', b'C', b'G', 10)
  let tem_g238s = make_snp(tem_wt, 238, b'A', b'G', b'C', 14)
  let tem_e240k = make_snp(tem_wt, 240, b'A', b'A', b'A', 12)
  let tem_v84i = make_snp(tem_wt, 84, b'A', b'T', b'C', 9)
  let tem_a184v = make_snp(tem_wt, 184, b'G', b'T', b'G', 9)

  alleles.push({ id: 0, family_id: 0, name: "blaTEM-1", seq: tem_wt, snps: [], drug_class_code: 1 })
  let tem3_snps = [tem_e104k, tem_g238s]
  alleles.push({ id: 1, family_id: 0, name: "blaTEM-3", seq: clone_with_snps(tem_wt, tem3_snps), snps: tem3_snps, drug_class_code: 2 })
  let tem10_snps = [tem_r164s, tem_e240k]
  alleles.push({ id: 2, family_id: 0, name: "blaTEM-10", seq: clone_with_snps(tem_wt, tem10_snps), snps: tem10_snps, drug_class_code: 2 })
  let tem52_snps = [tem_e104k, tem_m182t, tem_g238s]
  alleles.push({ id: 3, family_id: 0, name: "blaTEM-52", seq: clone_with_snps(tem_wt, tem52_snps), snps: tem52_snps, drug_class_code: 3 })
  let tem116_snps = [tem_v84i, tem_a184v]
  alleles.push({ id: 4, family_id: 0, name: "blaTEM-116", seq: clone_with_snps(tem_wt, tem116_snps), snps: tem116_snps, drug_class_code: 2 })

  edges.push({ from_allele: 0, to_allele: 1, snp: tem_e104k })
  edges.push({ from_allele: 1, to_allele: 3, snp: tem_m182t })
  edges.push({ from_allele: 0, to_allele: 2, snp: tem_r164s })
  edges.push({ from_allele: 0, to_allele: 4, snp: tem_v84i })

  // Family 1: blaCTX-M (876 bp)
  let ctx_len = 876
  family_lens[1] = ctx_len
  let ctx_wt = synth_scaffold(ctx_len, 0xC71C1502_BB67AE85UL)
  let ctx_a77v = make_snp(ctx_wt, 77, b'G', b'T', b'C', 10)
  let ctx_n117s = make_snp(ctx_wt, 117, b'A', b'G', b'C', 11)
  let ctx_s237a = make_snp(ctx_wt, 237, b'G', b'C', b'G', 12)
  let ctx_d240g = make_snp(ctx_wt, 240, b'G', b'G', b'T', 15)

  alleles.push({ id: 5, family_id: 1, name: "blaCTX-M-1", seq: ctx_wt, snps: [], drug_class_code: 3 })
  let ctx15_snps = [ctx_a77v, ctx_n117s, ctx_d240g]
  alleles.push({ id: 6, family_id: 1, name: "blaCTX-M-15", seq: clone_with_snps(ctx_wt, ctx15_snps), snps: ctx15_snps, drug_class_code: 3 })
  let ctx14_snps = [ctx_s237a]
  alleles.push({ id: 7, family_id: 1, name: "blaCTX-M-14", seq: clone_with_snps(ctx_wt, ctx14_snps), snps: ctx14_snps, drug_class_code: 3 })
  let ctx27_snps = [ctx_s237a, ctx_d240g]
  alleles.push({ id: 8, family_id: 1, name: "blaCTX-M-27", seq: clone_with_snps(ctx_wt, ctx27_snps), snps: ctx27_snps, drug_class_code: 3 })

  edges.push({ from_allele: 5, to_allele: 6, snp: ctx_d240g })
  edges.push({ from_allele: 5, to_allele: 7, snp: ctx_s237a })
  edges.push({ from_allele: 7, to_allele: 8, snp: ctx_d240g })

  // Family 2: blaKPC (882 bp)
  let kpc_len = 882
  family_lens[2] = kpc_len
  let kpc_wt = synth_scaffold(kpc_len, 0x4BC20303_3C6EF372UL)
  let kpc_d179y = make_snp(kpc_wt, 179, b'T', b'A', b'C', 16)
  let kpc_h274y = make_snp(kpc_wt, 274, b'T', b'A', b'T', 15)

  alleles.push({ id: 9, family_id: 2, name: "blaKPC-2", seq: kpc_wt, snps: [], drug_class_code: 4 })
  let kpc3_snps = [kpc_h274y]
  alleles.push({ id: 10, family_id: 2, name: "blaKPC-3", seq: clone_with_snps(kpc_wt, kpc3_snps), snps: kpc3_snps, drug_class_code: 4 })
  let kpc31_snps = [kpc_d179y]
  alleles.push({ id: 11, family_id: 2, name: "blaKPC-31", seq: clone_with_snps(kpc_wt, kpc31_snps), snps: kpc31_snps, drug_class_code: 5 })

  edges.push({ from_allele: 9, to_allele: 10, snp: kpc_h274y })
  edges.push({ from_allele: 9, to_allele: 11, snp: kpc_d179y })

  // Family 3: gyrA QRDR (600 bp)
  let gyr_len = 600
  family_lens[3] = gyr_len
  let gyr_wt = synth_scaffold(gyr_len, 0x67A80404_A54FF53AUL)
  let gyr_s83l = make_snp(gyr_wt, 83, b'T', b'T', b'G', 16)
  let gyr_d87n = make_snp(gyr_wt, 87, b'A', b'A', b'C', 14)

  alleles.push({ id: 12, family_id: 3, name: "gyrA-WT", seq: gyr_wt, snps: [], drug_class_code: 0 })
  let gyr83_snps = [gyr_s83l]
  alleles.push({ id: 13, family_id: 3, name: "gyrA-S83L", seq: clone_with_snps(gyr_wt, gyr83_snps), snps: gyr83_snps, drug_class_code: 6 })
  let gyr87_snps = [gyr_d87n]
  alleles.push({ id: 14, family_id: 3, name: "gyrA-D87N", seq: clone_with_snps(gyr_wt, gyr87_snps), snps: gyr87_snps, drug_class_code: 6 })
  let gyr_dbl_snps = [gyr_s83l, gyr_d87n]
  alleles.push({ id: 15, family_id: 3, name: "gyrA-S83L+D87N", seq: clone_with_snps(gyr_wt, gyr_dbl_snps), snps: gyr_dbl_snps, drug_class_code: 7 })

  edges.push({ from_allele: 12, to_allele: 13, snp: gyr_s83l })
  edges.push({ from_allele: 12, to_allele: 14, snp: gyr_d87n })
  edges.push({ from_allele: 13, to_allele: 15, snp: gyr_d87n })

  { alleles, edges, family_lens }
}

///|
/// Pileup table over a gene family's nucleotide coordinates (4 base counts per pos).
pub struct FamilyPileup {
  counts : FixedArray[Int]
  len : Int
}

///|
pub fn FamilyPileup::new(len : Int) -> FamilyPileup {
  { counts: FixedArray::make(len * 4, 0), len }
}

///|
pub fn FamilyPileup::add_read_bases(
  self : FamilyPileup,
  read : FixedArray[Byte],
  start_pos : Int,
) -> Unit {
  let rlen = read.length()
  for i = 0; i < rlen; i = i + 1 {
    let pos = start_pos + i
    if pos >= 0 && pos < self.len {
      let bidx = base_to_idx(read[i])
      let cell = pos * 4 + bidx
      self.counts[cell] = self.counts[cell] + 1
    }
  }
}

///|
pub fn FamilyPileup::codon_support(
  self : FamilyPileup,
  nt_offset : Int,
  codon : FixedArray[Byte],
  scorer : (Int, Int) -> Int,
) -> (Int, Int) {
  let mut match_votes = 0
  let mut total_depth = 0
  for j = 0; j < 3; j = j + 1 {
    let pos = nt_offset + j
    if pos >= 0 && pos < self.len {
      let target_idx = base_to_idx(codon[j])
      let base_off = pos * 4
      let mut pos_depth = 0
      for b = 0; b < 4; b = b + 1 {
        pos_depth = pos_depth + self.counts[base_off + b]
      }
      let target_depth = self.counts[base_off + target_idx]
      match_votes = match_votes + scorer(target_depth, pos_depth)
      total_depth = total_depth + pos_depth
    }
  }
  (match_votes, total_depth)
}
