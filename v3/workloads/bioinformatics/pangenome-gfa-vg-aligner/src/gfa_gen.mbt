// ============================================================================
// Deterministic GFA v1.1 Pangenome Variation Graph Generator
// ============================================================================
// Synthesizes a valid GFA v1.1 document containing:
//   - H (header: VN:Z:1.1)
//   - S (segments with DNA sequences + LN:i / SN:Z / SO:i tags)
//   - L (bidirected links with '+'/'-' orientations and 0M overlaps, including
//        true structural inversion links where segments are traversed '-')
//   - P (6 complete diploid/population haplotype paths across all variant sites)

fn prng_next(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn dna_base_byte(idx : Int) -> Byte {
  match idx & 3 {
    0 => b'A'
    1 => b'C'
    2 => b'G'
    _ => b'T'
  }
}

fn gen_dna_seq(rng : Ref[UInt64], len : Int) -> String {
  let buf = @buffer.Buffer(capacity=len)
  for i = 0; i < len; i = i + 1 {
    let r = prng_next(rng)
    buf.write_byte(dna_base_byte((r & 3UL).to_int()))
  }
  // Convert ASCII DNA bytes cleanly into a String via char array
  let bs = buf.to_bytes()
  let sb = StringBuilder::new(size_hint=len)
  for i = 0; i < bs.length(); i = i + 1 {
    sb.write_char(bs[i].to_int().unsafe_to_char())
  }
  sb.to_string()
}

fn mutate_dna_seq(src : String, rng : Ref[UInt64], num_muts : Int) -> String {
  let n = src.length()
  let arr : Array[Char] = Array::new(capacity=n)
  for i = 0; i < n; i = i + 1 {
    arr.push(src[i].to_int().unsafe_to_char())
  }
  let bases = ['A', 'C', 'G', 'T']
  for m = 0; m < num_muts; m = m + 1 {
    let pos = (prng_next(rng) % n.to_uint64()).to_int()
    let cur = arr[pos]
    let cur_idx = match cur {
      'A' => 0
      'C' => 1
      'G' => 2
      _ => 3
    }
    let alt_idx = (cur_idx + 1 + (prng_next(rng) % 3UL).to_int()) & 3
    arr[pos] = bases[alt_idx]
  }
  let sb = StringBuilder::new(size_hint=n)
  for i = 0; i < n; i = i + 1 {
    sb.write_char(arr[i])
  }
  sb.to_string()
}

fn write_seg(
  buf : @buffer.Buffer,
  id : Int,
  seq : String,
  coord : Int,
) -> Unit {
  buf.write_string_utf8("S\ts")
  buf.write_string_utf8(id.to_string())
  buf.write_string_utf8("\t")
  buf.write_string_utf8(seq)
  buf.write_string_utf8("\tLN:i:")
  buf.write_string_utf8(seq.length().to_string())
  buf.write_string_utf8("\tSN:Z:chr22_pan\tSO:i:")
  buf.write_string_utf8(coord.to_string())
  buf.write_byte(b'\n')
}

fn write_link(
  buf : @buffer.Buffer,
  from_id : Int,
  from_rev : Bool,
  to_id : Int,
  to_rev : Bool,
) -> Unit {
  buf.write_string_utf8("L\ts")
  buf.write_string_utf8(from_id.to_string())
  buf.write_string_utf8(if from_rev { "\t-\ts" } else { "\t+\ts" })
  buf.write_string_utf8(to_id.to_string())
  buf.write_string_utf8(if to_rev { "\t-\t0M\n" } else { "\t+\t0M\n" })
}

/// Generate a rich GFA v1.1 pangenome graph covering 26 variant sites:
///   - Biallelic SNP bubbles
///   - Insertion/deletion bubbles (skip-edge indels)
///   - Multi-allelic 3-branch complex snarls
///   - Bidirected structural inversions (same segment traversed '+' or '-')
/// plus 6 population haplotype paths (`P` records).
fn generate_gfa_v11() -> Bytes {
  let rng : Ref[UInt64] = { val: 0x6FA1_1B10_C0DE_2026UL }
  let buf = @buffer.Buffer(capacity=16384)
  buf.write_string_utf8("H\tVN:Z:1.1\n")

  let num_haps = 6
  let hap_steps : Array[Array[(Int, Bool)]] = Array::new(capacity=num_haps)
  for h = 0; h < num_haps; h = h + 1 {
    hap_steps.push(Array::new(capacity=96))
  }

  let mut next_id = 1
  let mut ref_coord = 0
  let num_sites = 26

  // Initial anchor segment
  let mut prev_anchor = next_id
  next_id = next_id + 1
  let s0 = gen_dna_seq(rng, 44)
  write_seg(buf, prev_anchor, s0, ref_coord)
  ref_coord = ref_coord + s0.length()
  for h = 0; h < num_haps; h = h + 1 {
    hap_steps[h].push((prev_anchor, false))
  }

  for site = 0; site < num_sites; site = site + 1 {
    let site_kind = site % 4

    // Next conserved anchor segment
    let anchor_len = 36 + (prng_next(rng) % 24UL).to_int()
    let anchor_seq = gen_dna_seq(rng, anchor_len)

    if site_kind == 0 {
      // Biallelic SNP / MNV bubble (2 parallel segments of equal length)
      let a_id = next_id
      let b_id = next_id + 1
      let next_anchor = next_id + 2
      next_id = next_id + 3

      let alen = 18 + (prng_next(rng) % 14UL).to_int()
      let seq_a = gen_dna_seq(rng, alen)
      let seq_b = mutate_dna_seq(seq_a, rng, 2)

      write_seg(buf, a_id, seq_a, ref_coord)
      write_seg(buf, b_id, seq_b, ref_coord)
      ref_coord = ref_coord + alen
      write_seg(buf, next_anchor, anchor_seq, ref_coord)
      ref_coord = ref_coord + anchor_len

      write_link(buf, prev_anchor, false, a_id, false)
      write_link(buf, prev_anchor, false, b_id, false)
      write_link(buf, a_id, false, next_anchor, false)
      write_link(buf, b_id, false, next_anchor, false)

      let mask = prng_next(rng)
      for h = 0; h < num_haps; h = h + 1 {
        let pick_b = h > 0 && ((mask >> h) & 1UL) == 1UL
        hap_steps[h].push((if pick_b { b_id } else { a_id }, false))
        hap_steps[h].push((next_anchor, false))
      }
      prev_anchor = next_anchor
    } else if site_kind == 1 {
      // Insertion / Deletion bubble: optional segment OR direct skip edge
      let ins_id = next_id
      let next_anchor = next_id + 1
      next_id = next_id + 2

      let ilen = 9 + (prng_next(rng) % 12UL).to_int()
      let seq_ins = gen_dna_seq(rng, ilen)
      write_seg(buf, ins_id, seq_ins, ref_coord)
      ref_coord = ref_coord + ilen
      write_seg(buf, next_anchor, anchor_seq, ref_coord)
      ref_coord = ref_coord + anchor_len

      write_link(buf, prev_anchor, false, ins_id, false)
      write_link(buf, ins_id, false, next_anchor, false)
      write_link(buf, prev_anchor, false, next_anchor, false) // deletion skip edge

      for h = 0; h < num_haps; h = h + 1 {
        let has_ins = (h + site) % 3 != 0
        if has_ins {
          hap_steps[h].push((ins_id, false))
        }
        hap_steps[h].push((next_anchor, false))
      }
      prev_anchor = next_anchor
    } else if site_kind == 2 {
      // Multi-allelic 3-branch complex snarl (ref, alt1, alt2 with length variation)
      let a0 = next_id
      let a1 = next_id + 1
      let a2 = next_id + 2
      let next_anchor = next_id + 3
      next_id = next_id + 4

      let len0 = 22 + (prng_next(rng) % 10UL).to_int()
      let seq0 = gen_dna_seq(rng, len0)
      let seq1 = mutate_dna_seq(seq0, rng, 3)
      let seq2 = gen_dna_seq(rng, len0 - 4)

      write_seg(buf, a0, seq0, ref_coord)
      write_seg(buf, a1, seq1, ref_coord)
      write_seg(buf, a2, seq2, ref_coord)
      ref_coord = ref_coord + len0
      write_seg(buf, next_anchor, anchor_seq, ref_coord)
      ref_coord = ref_coord + anchor_len

      write_link(buf, prev_anchor, false, a0, false)
      write_link(buf, prev_anchor, false, a1, false)
      write_link(buf, prev_anchor, false, a2, false)
      write_link(buf, a0, false, next_anchor, false)
      write_link(buf, a1, false, next_anchor, false)
      write_link(buf, a2, false, next_anchor, false)

      for h = 0; h < num_haps; h = h + 1 {
        let pick = match (h + site) % 3 {
          0 => a0
          1 => a1
          _ => a2
        }
        hap_steps[h].push((pick, false))
        hap_steps[h].push((next_anchor, false))
      }
      prev_anchor = next_anchor
    } else {
      // Bidirected Structural Inversion snarl:
      // Single GFA segment `inv_id` traversed forward (`+`) by some haplotypes
      // and reverse-complement (`-`) by carrier haplotypes!
      let inv_id = next_id
      let next_anchor = next_id + 1
      next_id = next_id + 2

      let inv_len = 28 + (prng_next(rng) % 14UL).to_int()
      let inv_seq = gen_dna_seq(rng, inv_len)
      write_seg(buf, inv_id, inv_seq, ref_coord)
      ref_coord = ref_coord + inv_len
      write_seg(buf, next_anchor, anchor_seq, ref_coord)
      ref_coord = ref_coord + anchor_len

      // Forward path: prev_anchor+ -> inv_id+ -> next_anchor+
      write_link(buf, prev_anchor, false, inv_id, false)
      write_link(buf, inv_id, false, next_anchor, false)
      // Inverted path: prev_anchor+ -> inv_id- -> next_anchor+
      write_link(buf, prev_anchor, false, inv_id, true)
      write_link(buf, inv_id, true, next_anchor, false)

      for h = 0; h < num_haps; h = h + 1 {
        let is_inv = h == 2 || h == 4 || (h == 5 && (site & 1) == 1)
        hap_steps[h].push((inv_id, is_inv))
        hap_steps[h].push((next_anchor, false))
      }
      prev_anchor = next_anchor
    }
  }

  // Emit 6 GFA v1.1 P (Path) records
  for h = 0; h < num_haps; h = h + 1 {
    buf.write_string_utf8("P\thap")
    buf.write_string_utf8(h.to_string())
    buf.write_byte(b'\t')
    let steps = hap_steps[h]
    for i = 0; i < steps.length(); i = i + 1 {
      if i > 0 {
        buf.write_byte(b',')
      }
      let (sid, is_rev) = steps[i]
      buf.write_byte(b's')
      buf.write_string_utf8(sid.to_string())
      buf.write_byte(if is_rev { b'-' } else { b'+' })
    }
    buf.write_string_utf8("\t*\n")
  }

  buf.to_bytes()
}
