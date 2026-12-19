///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn xorshift64(state : Ref[UInt64]) -> UInt64 {
  let mut x = state.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  state.val = x
  x
}

///|
/// Synthesize a 100bp read from an allele (possibly reverse-complemented) with ~1.2% sequencing errors.
fn synth_read(
  allele : AlleleDef,
  rng : Ref[UInt64],
  read_len : Int,
) -> (FixedArray[Byte], Int, Bool) {
  let seq = allele.seq
  let slen = seq.length()
  let max_start = slen - read_len
  let start = (xorshift64(rng) % max_start.to_uint64()).to_int()
  let rev = (xorshift64(rng) & 1UL) == 1UL
  let read = FixedArray::make(read_len, b'A')
  for i = 0; i < read_len; i = i + 1 {
    let raw = if rev {
      idx_to_base(comp_idx(base_to_idx(seq[start + read_len - 1 - i])))
    } else {
      seq[start + i]
    }
    let roll = (xorshift64(rng) % 1000UL).to_int()
    if roll < 12 {
      let mut_idx = (base_to_idx(raw) + 1 + (roll % 3)) & 3
      read[i] = idx_to_base(mut_idx)
    } else {
      read[i] = raw
    }
  }
  (read, start, rev)
}

///|
/// Align read locally to find exact starting offset against the best family backbone
/// using seeded k-mer anchoring + Hamming verification.
fn anchor_read_to_family(
  read : FixedArray[Byte],
  backbone : FixedArray[Byte],
  rev : Bool,
) -> (Int, Int) {
  let rlen = read.length()
  let blen = backbone.length()
  let mut best_pos = 0
  let mut best_mismatches = rlen + 1
  let max_pos = blen - rlen
  // Fast anchor every 4bp using 8-bp prefix match, then refine
  for pos = 0; pos <= max_pos; pos = pos + 1 {
    let mut mm = 0
    for i = 0; i < rlen; i = i + 1 {
      let rb = if rev {
        idx_to_base(comp_idx(base_to_idx(read[rlen - 1 - i])))
      } else {
        read[i]
      }
      if rb != backbone[pos + i] {
        mm = mm + 1
        if mm >= best_mismatches {
          break
        }
      }
    }
    if mm < best_mismatches {
      best_mismatches = mm
      best_pos = pos
    }
  }
  (best_pos, best_mismatches)
}

///|
fn verify_family_allele(
  graph : AlleleGraph,
  family_id : Int,
  pileup : FamilyPileup,
  kmer_hits : FixedArray[Int],
  unique_hits : FixedArray[Int],
  codon_scorer : (Int, Int) -> Int,
  filter_fn : (AlleleDef) -> Bool,
) -> (Int, Int, UInt64) {
  let mut best_id = -1
  let mut best_score = -1000000
  let mut best_drug = 0
  let mut summary_hash = 0UL

  // Gather all SNP positions in this family to penalize missing mutant SNPs on WT/sub-alleles
  let family_snps : Array[SnpMutation] = []
  for e = 0; e < graph.edges.length(); e = e + 1 {
    let edge = graph.edges[e]
    if graph.alleles[edge.to_allele].family_id == family_id {
      family_snps.push(edge.snp)
    }
  }

  for a = 0; a < graph.alleles.length(); a = a + 1 {
    let al = graph.alleles[a]
    if al.family_id != family_id || !filter_fn(al) {
      continue
    }
    let mut score = kmer_hits[a] * 2 + unique_hits[a] * 25
    // Evaluate every SNP site in the family against this allele's genotype
    for s = 0; s < family_snps.length(); s = s + 1 {
      let site = family_snps[s]
      let mut has_mut = false
      for k = 0; k < al.snps.length(); k = k + 1 {
        if al.snps[k].codon_pos == site.codon_pos {
          has_mut = true
          break
        }
      }
      let expected_codon = if has_mut { site.mut_codon } else { site.wt_codon }
      let (votes, depth) = pileup.codon_support(
        site.nt_offset,
        expected_codon,
        codon_scorer,
      )
      if depth > 0 {
        score = score + votes * site.weight
      }
    }
    summary_hash = mix64(summary_hash, score.to_uint64() ^ (a.to_uint64() << 32))
    if score > best_score {
      best_score = score
      best_id = al.id
      best_drug = al.drug_class_code
    }
  }
  (best_id, best_drug, summary_hash)
}

///|
pub fn benchmark() -> UInt64 {
  let graph = build_amr_graph()
  let k = 15
  let trie = KmerTrie::new(k)
  let sb = StringBuilder::new(size_hint=256)

  // Index all 16 alleles into the WasmGC k-mer trie
  for a = 0; a < graph.alleles.length(); a = a + 1 {
    let al = graph.alleles[a]
    let seq = al.seq
    let limit = seq.length() - k
    for off = 0; off <= limit; off = off + 1 {
      trie.insert_canonical(seq, off, al.id, al.family_id)
    }
  }

  let mut digest = 14695981039346656037UL
  digest = mix64(digest, trie.node_count.to_uint64())

  // 4 clinical isolate sequencing scenarios with closely related AMR alleles
  let scenarios : FixedArray[FixedArray[Int]] = [
    [3, 15], // blaTEM-52 + gyrA-S83L+D87N
    [6, 11], // blaCTX-M-15 + blaKPC-31
    [2, 8, 9], // blaTEM-10 + blaCTX-M-27 + blaKPC-2
    [1, 10, 13], // blaTEM-3 + blaKPC-3 + gyrA-S83L
  ]

  // Typed function references passed to SNP verifier
  let codon_scorer : (Int, Int) -> Int = fn(target_depth : Int, total_depth : Int) -> Int {
    if total_depth == 0 {
      0
    } else if target_depth * 10 >= total_depth * 7 {
      12
    } else if target_depth * 10 >= total_depth * 4 {
      3
    } else {
      -18
    }
  }
  let active_filter : (AlleleDef) -> Bool = fn(al : AlleleDef) -> Bool {
    al.seq.length() >= 300
  }

  let rng : Ref[UInt64] = { val: 0x517CC1B727220A95UL }
  let read_len = 96

  for sc = 0; sc < scenarios.length(); sc = sc + 1 {
    let active = scenarios[sc]
    let kmer_hits = FixedArray::make(graph.alleles.length(), 0)
    let unique_hits = FixedArray::make(graph.alleles.length(), 0)
    let pileups : FixedArray[FamilyPileup] = [
      FamilyPileup::new(graph.family_lens[0]),
      FamilyPileup::new(graph.family_lens[1]),
      FamilyPileup::new(graph.family_lens[2]),
      FamilyPileup::new(graph.family_lens[3]),
    ]

    let n_reads = 220
    for r = 0; r < n_reads; r = r + 1 {
      let target_id = active[r % active.length()]
      let al = graph.alleles[target_id]
      let (read, _, _rev) = synth_read(al, rng, read_len)

      // Map k-mers across WasmGC trie
      let fam_votes = FixedArray::make(4, 0)
      let k_limit = read_len - k
      for off = 0; off <= k_limit; off = off + 1 {
        let (amask, fmask, is_uniq) = trie.query_canonical(read, off)
        if amask != 0U {
          for a = 0; a < graph.alleles.length(); a = a + 1 {
            if (amask & (1U << a)) != 0U {
              kmer_hits[a] = kmer_hits[a] + 1
              if is_uniq {
                unique_hits[a] = unique_hits[a] + 1
              }
            }
          }
          for f = 0; f < 4; f = f + 1 {
            if (fmask & (1U << f)) != 0U {
              fam_votes[f] = fam_votes[f] + 1
            }
          }
        }
      }

      // Pick winning gene family for read, anchor to family scaffold, and update SNP pileup
      let mut best_fam = -1
      let mut best_fv = 2
      for f = 0; f < 4; f = f + 1 {
        if fam_votes[f] > best_fv {
          best_fv = fam_votes[f]
          best_fam = f
        }
      }
      if best_fam >= 0 {
        let fam_rep_idx = match best_fam {
          0 => 0
          1 => 5
          2 => 9
          _ => 12
        }
        let backbone = graph.alleles[fam_rep_idx].seq
        let (fwd_pos, fwd_mm) = anchor_read_to_family(read, backbone, false)
        let (rev_pos, rev_mm) = anchor_read_to_family(read, backbone, true)
        let orient_read = FixedArray::make(read_len, b'A')
        let use_pos = if rev_mm < fwd_mm {
          for i = 0; i < read_len; i = i + 1 {
            orient_read[i] = idx_to_base(
              comp_idx(base_to_idx(read[read_len - 1 - i])),
            )
          }
          rev_pos
        } else {
          for i = 0; i < read_len; i = i + 1 {
            orient_read[i] = read[i]
          }
          fwd_pos
        }
        let min_mm = if rev_mm < fwd_mm { rev_mm } else { fwd_mm }
        if min_mm <= 18 {
          pileups[best_fam].add_read_bases(orient_read, use_pos)
        }
      }
    }

    // Verify AMR calls across all 4 gene families
    for f = 0; f < 4; f = f + 1 {
      let mut fam_total_hits = 0
      for a = 0; a < graph.alleles.length(); a = a + 1 {
        if graph.alleles[a].family_id == f {
          fam_total_hits = fam_total_hits + kmer_hits[a]
        }
      }
      if fam_total_hits > 100 {
        let (called_id, drug_code, fhash) = verify_family_allele(
          graph,
          f,
          pileups[f],
          kmer_hits,
          unique_hits,
          codon_scorer,
          active_filter,
        )
        sb.write_string(graph.alleles[called_id].name)
        sb.write_char(';')
        digest = mix64(digest, called_id.to_uint64())
        digest = mix64(digest, drug_code.to_uint64())
        digest = mix64(digest, fhash)
      }
    }
  }

  let report = sb.to_string()
  for i = 0; i < report.length(); i = i + 1 {
    digest = mix64(digest, report[i].to_uint64())
  }
  digest
}
