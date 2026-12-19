// ============================================================================
// IMGT/HLA Multi-Exon Reference Database & Paired-End Read Simulator
// ============================================================================

struct HlaAllele {
  id : Int
  locus : Int // 0=HLA-A, 1=HLA-B, 2=HLA-C, 3=HLA-DRB1, 4=HLA-DQB1
  field1 : Int
  field2 : Int
  field3 : Int
  field4 : Int
  prior_freq : Double
  exon2 : Bytes
  exon3 : Bytes
  exon4 : Bytes
}

struct PairedRead {
  id : Int
  true_locus : Int
  true_allele : Int
  r1 : Bytes
  q1 : Bytes // Phred offset 0..40
  r2 : Bytes
  q2 : Bytes
}

struct HlaLocusPanel {
  locus_id : Int
  locus_name : String
  alleles : Array[HlaAllele]
  truth_u : Int
  truth_v : Int
}

fn prng_next(state : Ref[UInt64]) -> UInt64 {
  let mut z = state.val + 0x9E3779B97F4A7C15UL
  state.val = z
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 0x100000001B3UL
  x ^ (x >> 32)
}

fn base_of(idx : Int) -> Byte {
  match idx & 3 {
    0 => b'A'
    1 => b'C'
    2 => b'G'
    _ => b'T'
  }
}

fn base_code(b : Byte) -> Int {
  match b {
    b'A' => 0
    b'C' => 1
    b'G' => 2
    b'T' => 3
    _ => 0
  }
}

fn mutate_exon(
  backbone : Bytes,
  snp_positions : Array[Int],
  rng : Ref[UInt64],
  alt_shift : Int,
) -> Bytes {
  let n = backbone.length()
  let buf = @buffer.Buffer(capacity=n)
  let mut snp_ptr = 0
  for i = 0; i < n; i = i + 1 {
    let mut b = backbone[i]
    if snp_ptr < snp_positions.length() && snp_positions[snp_ptr] == i {
      let cur = base_code(b)
      let delta = 1 + ((prng_next(rng).to_int().abs() + alt_shift) % 3)
      b = base_of(cur + delta)
      snp_ptr = snp_ptr + 1
    }
    buf.write_byte(b)
  }
  buf.to_bytes()
}

fn make_backbone(len : Int, rng : Ref[UInt64]) -> Bytes {
  let buf = @buffer.Buffer(capacity=len)
  for i = 0; i < len; i = i + 1 {
    buf.write_byte(base_of((prng_next(rng) & 3UL).to_int()))
  }
  buf.to_bytes()
}

/// Build 5 classical HLA loci (HLA-A, HLA-B, HLA-C, HLA-DRB1, HLA-DQB1)
/// with hierarchical lineage polymorphisms across Exons 2, 3, and 4 so
/// alleles share conserved motifs, G-group ambiguities, and 4-field variants.
fn build_imgt_panels(rng : Ref[UInt64]) -> Array[HlaLocusPanel] {
  let names = ["HLA-A", "HLA-B", "HLA-C", "HLA-DRB1", "HLA-DQB1"]
  let counts = [28, 32, 24, 24, 18]
  let panels : Array[HlaLocusPanel] = Array::new(capacity=5)

  // Shared paralogous Class I / Class II ancestor motif blocks
  let class1_e2 = make_backbone(210, rng)
  let class1_e3 = make_backbone(216, rng)
  let class1_e4 = make_backbone(210, rng)
  let class2_e2 = make_backbone(210, rng)
  let class2_e3 = make_backbone(216, rng)
  let class2_e4 = make_backbone(210, rng)

  for loc = 0; loc < 5; loc = loc + 1 {
    let is_class1 = loc < 3
    let base_e2 = if is_class1 { class1_e2 } else { class2_e2 }
    let base_e3 = if is_class1 { class1_e3 } else { class2_e3 }
    let base_e4 = if is_class1 { class1_e4 } else { class2_e4 }

    // Locus-specific divergence backbone
    let loc_snps_e2 = [14 + loc * 3, 47 + loc * 2, 88 + loc, 134, 177 - loc]
    let loc_snps_e3 = [19 + loc * 2, 62, 105 + loc, 148, 191 - loc]
    let loc_snps_e4 = [25, 71 + loc, 118, 163 - loc]
    let loc_e2 = mutate_exon(base_e2, loc_snps_e2, rng, loc + 1)
    let loc_e3 = mutate_exon(base_e3, loc_snps_e3, rng, loc + 2)
    let loc_e4 = mutate_exon(base_e4, loc_snps_e4, rng, loc + 3)

    let n_alleles = counts[loc]
    let n_lineages = 6
    let lineage_e2 : Array[Bytes] = Array::new(capacity=n_lineages)
    let lineage_e3 : Array[Bytes] = Array::new(capacity=n_lineages)
    for lin = 0; lin < n_lineages; lin = lin + 1 {
      let s2 = [22 + lin * 5, 58 + lin * 4, 112 + lin * 3, 155 + lin * 2]
      let s3 = [31 + lin * 4, 77 + lin * 3, 129 + lin * 4, 172 + lin * 2]
      lineage_e2.push(mutate_exon(loc_e2, s2, rng, lin + 1))
      lineage_e3.push(mutate_exon(loc_e3, s3, rng, lin + 2))
    }

    let alleles : Array[HlaAllele] = Array::new(capacity=n_alleles)
    let mut freq_sum = 0.0
    let raw_freqs : Array[Double] = Array::new(capacity=n_alleles)

    for a = 0; a < n_alleles; a = a + 1 {
      let lin = a % n_lineages
      let sub = a / n_lineages
      let f1 = (lin + 1) * 2 + loc
      let f2 = (sub + 1)
      let f3 = (a % 3) + 1
      let f4 = (a % 2) + 1

      // Exon 2 & 3 distinguish 2-field protein groups; Exon 4 resolves 3/4-field synonymous groups
      let e2 = if sub == 0 {
        lineage_e2[lin]
      } else {
        mutate_exon(lineage_e2[lin], [39 + sub * 7, 141 + sub * 5], rng, sub)
      }
      let e3 = if sub <= 1 {
        lineage_e3[lin]
      } else {
        mutate_exon(lineage_e3[lin], [44 + sub * 6, 161 + sub * 4], rng, sub)
      }
      let e4 = mutate_exon(loc_e4, [33 + a * 3 % 150, 96 + (a * 5) % 90], rng, a)

      let wf = 1.0 / (1.0 + (a % 7).to_double() * 0.45)
      raw_freqs.push(wf)
      freq_sum = freq_sum + wf
      alleles.push({
        id: a,
        locus: loc,
        field1: f1,
        field2: f2,
        field3: f3,
        field4: f4,
        prior_freq: wf,
        exon2: e2,
        exon3: e3,
        exon4: e4,
      })
    }

    for a = 0; a < n_alleles; a = a + 1 {
      let al = alleles[a]
      alleles[a] = {
        id: al.id,
        locus: al.locus,
        field1: al.field1,
        field2: al.field2,
        field3: al.field3,
        field4: al.field4,
        prior_freq: raw_freqs[a] / freq_sum,
        exon2: al.exon2,
        exon3: al.exon3,
        exon4: al.exon4,
      }
    }

    let truth_u = (loc * 5 + 1) % n_alleles
    let truth_v = if loc == 4 {
      truth_u // homozygous DQB1 test case
    } else {
      (truth_u + 7) % n_alleles // heterozygous test case
    }

    panels.push({
      locus_id: loc,
      locus_name: names[loc],
      alleles,
      truth_u,
      truth_v,
    })
  }

  panels
}

fn revcomp_bytes(seq : Bytes) -> Bytes {
  let n = seq.length()
  let buf = @buffer.Buffer(capacity=n)
  for i = n - 1; i >= 0; i = i - 1 {
    let c = match seq[i] {
      b'A' => b'T'
      b'T' => b'A'
      b'C' => b'G'
      b'G' => b'C'
      _ => b'N'
    }
    buf.write_byte(c)
  }
  buf.to_bytes()
}

fn sample_paired_reads(
  panels : Array[HlaLocusPanel],
  reads_per_locus : Int,
  rng : Ref[UInt64],
) -> Array[PairedRead] {
  let reads : Array[PairedRead] = Array::new(
    capacity=panels.length() * reads_per_locus,
  )
  let rlen = 64

  for loc = 0; loc < panels.length(); loc = loc + 1 {
    let panel = panels[loc]
    for k = 0; k < reads_per_locus; k = k + 1 {
      let use_v = (k & 1) == 1
      let aid = if use_v { panel.truth_v } else { panel.truth_u }
      let allele = panel.alleles[aid]
      let exon_choice = k % 3
      let src_seq = if exon_choice == 0 {
        allele.exon2
      } else if exon_choice == 1 {
        allele.exon3
      } else {
        allele.exon4
      }

      let max_off = src_seq.length() - rlen - 18
      let off1 = (prng_next(rng) % max_off.to_uint64()).to_int()
      let off2 = off1 + 18

      let r1_buf = @buffer.Buffer(capacity=rlen)
      let q1_buf = @buffer.Buffer(capacity=rlen)
      let r2_raw = @buffer.Buffer(capacity=rlen)
      let q2_buf = @buffer.Buffer(capacity=rlen)

      for p = 0; p < rlen; p = p + 1 {
        let mut b1 = src_seq[off1 + p]
        let mut qual1 = 30 + (prng_next(rng) % 9UL).to_int()
        // Inject realistic ~1.5% sequencing error
        if (prng_next(rng) % 67UL) == 0UL {
          b1 = base_of(base_code(b1) + 1 + (p & 1))
          qual1 = 14 + (prng_next(rng) % 7UL).to_int()
        }
        r1_buf.write_byte(b1)
        q1_buf.write_byte(qual1.to_byte())

        let mut b2 = src_seq[off2 + p]
        let mut qual2 = 30 + (prng_next(rng) % 9UL).to_int()
        if (prng_next(rng) % 71UL) == 0UL {
          b2 = base_of(base_code(b2) + 1 + ((p + 1) & 1))
          qual2 = 15 + (prng_next(rng) % 7UL).to_int()
        }
        r2_raw.write_byte(b2)
        q2_buf.write_byte(qual2.to_byte())
      }

      reads.push({
        id: reads.length(),
        true_locus: loc,
        true_allele: aid,
        r1: r1_buf.to_bytes(),
        q1: q1_buf.to_bytes(),
        r2: revcomp_bytes(r2_raw.to_bytes()),
        q2: q2_buf.to_bytes(),
      })
    }
  }

  reads
}
