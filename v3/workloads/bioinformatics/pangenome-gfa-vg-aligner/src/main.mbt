// ============================================================================
// Pangenome GFA v1.1 Bidirected Variation-Graph Aligner Benchmark Entrypoint
// ============================================================================

/// Reconstruct full DNA sequence of a GFA P haplotype path for read simulation
fn materialize_haplotype_seq(doc : GfaDocument, path : GfaPath) -> Bytes {
  let buf = @buffer.Buffer(capacity=2048)
  for i = 0; i < path.steps.length(); i = i + 1 {
    let st = path.steps[i]
    let seg = doc.segments[st.seg_idx]
    let s = if st.is_rev { seg.rc_seq } else { seg.seq }
    for j = 0; j < s.length(); j = j + 1 {
      buf.write_byte(s[j])
    }
  }
  buf.to_bytes()
}

/// Synthesize 30 diverse sequencing reads derived from the 6 GFA haplotype paths:
/// includes SNP/indel-spanning reads, inversion-spanning reads, sequencing errors
/// (substitutions + 1-2 bp indels), and recombinant haplotype switches.
fn synthesize_graph_queries(doc : GfaDocument) -> Array[Bytes] {
  let rng : Ref[UInt64] = { val: 0xA116_9FA1_5EED_4242UL }
  let hap_seqs : Array[Bytes] = Array::new(capacity=doc.paths.length())
  for h = 0; h < doc.paths.length(); h = h + 1 {
    hap_seqs.push(materialize_haplotype_seq(doc, doc.paths[h]))
  }

  let num_reads = 30
  let reads : Array[Bytes] = Array::new(capacity=num_reads)
  let bases = [b'A', b'C', b'G', b'T']

  for r = 0; r < num_reads; r = r + 1 {
    let h1 = r % hap_seqs.length()
    let seq1 = hap_seqs[h1]
    let rlen = 110 + (r % 5) * 14
    let max_off = seq1.length() - rlen - 4
    let off = (r * 57 + (prng_next(rng) % 29UL).to_int()) % max_off

    let buf = @buffer.Buffer(capacity=rlen + 4)
    let is_recomb = r % 5 == 0
    let h2 = (h1 + 2) % hap_seqs.length()
    let seq2 = hap_seqs[h2]
    let mid = rlen / 2

    for i = 0; i < rlen; i = i + 1 {
      // Introduce a 1 bp deletion in every 4th read
      if (r % 4) == 1 && i == mid + 11 {
        continue
      }
      let src_base = if is_recomb && i >= mid && off + i < seq2.length() {
        seq2[off + i]
      } else {
        seq1[off + i]
      }
      // Introduce 2 sequencing substitution errors per read
      let b = if i == 23 || i == rlen - 29 {
        let alt = (encode_base_2bit(src_base) + 1 + (r & 1)) & 3
        bases[alt]
      } else {
        src_base
      }
      buf.write_byte(b)
      // Introduce a 1 bp insertion in every 6th read
      if (r % 6) == 2 && i == mid - 9 {
        buf.write_byte(bases[(prng_next(rng) & 3UL).to_int()])
      }
    }
    reads.push(buf.to_bytes())
  }
  reads
}

fn mix64(acc : UInt64, val : UInt64) -> UInt64 {
  let mut x = acc ^ (val + 0x9e3779b97f4a7c15UL)
  x = x * 0xbf58476d1ce4e5b9UL
  x ^ (x >> 29)
}

fn cigar_kind_code(k : CigarKind) -> Int {
  match k {
    OpMatch => 1
    OpMismatch => 2
    OpIns => 3
    OpDel => 4
  }
}

pub fn benchmark() -> UInt64 {
  // 1. Synthesize & parse GFA v1.1 pangenome graph (H/S/L/P records + tags)
  let gfa_bytes = generate_gfa_v11()
  let doc = parse_gfa_v11(gfa_bytes)

  // 2. Build WasmGC bidirected variation graph & Kahn topological DAG ordering
  let vg = build_vg_graph(doc)

  // 3. Index intra-node and cross-edge junction k-mers into @hashmap.HashMap
  let seed_index = build_graph_seed_index(vg)

  // 4. Typed function-reference scoring strategies (DNA affine-gap + chaining)
  let scoring : ScoringModel = {
    subst: fn(a : Byte, b : Byte) -> Int { if a == b { 2 } else { -4 } },
    gap_pen: fn(is_open : Bool) -> Int { if is_open { 6 } else { 1 } },
  }
  let chain_gap_fn : (Int, Int) -> Int = fn(dq : Int, dg : Int) -> Int {
    let diff = abs_int(dq - dg)
    diff * 2 + (dq >> 4)
  }

  // 5. Generate 30 realistic reads & align every read via seed->chain->banded POA DP->traceback
  let queries = synthesize_graph_queries(doc)

  let mut hash : UInt64 = 0xcbf29ce484222325UL
  hash = mix64(hash, doc.segments.length().to_uint64())
  hash = mix64(hash, doc.links.length().to_uint64())
  hash = mix64(hash, doc.paths.length().to_uint64())
  hash = mix64(hash, vg.nodes.length().to_uint64())
  hash = mix64(hash, vg.num_inverted_nodes.to_uint64())
  hash = mix64(hash, vg.num_snarl_branches.to_uint64())
  hash = mix64(hash, seed_index.total_seeds.to_uint64())

  let mut exact_verified_reads = 0
  let mut inv_spanning_reads = 0
  let mut total_dp_cells : UInt64 = 0
  let mut total_score : Int = 0

  for qi = 0; qi < queries.length(); qi = qi + 1 {
    let q = queries[qi]
    let chain = chain_query_seeds(seed_index, q, chain_gap_fn)
    let grid = run_banded_poa_align(vg, q, chain, scoring, 22)
    let aln = traceback_and_verify(vg, q, grid, scoring, doc.paths.length())

    total_dp_cells = total_dp_cells + grid.cells_evaluated.to_uint64()
    total_score = total_score + aln.score
    if aln.score == aln.verified_score && aln.matches > 50 {
      exact_verified_reads = exact_verified_reads + 1
    }
    if aln.used_inversion {
      inv_spanning_reads = inv_spanning_reads + 1
    }

    hash = mix64(hash, (aln.score & 0xFFFF).to_uint64())
    hash = mix64(hash, (aln.verified_score & 0xFFFF).to_uint64())
    hash = mix64(hash, ((aln.matches << 16) | (aln.mismatches << 8) | aln.indels).to_uint64())
    hash = mix64(hash, ((aln.best_hap_id << 12) | aln.best_hap_shared).to_uint64())
    hash = mix64(hash, chain.score.to_uint64())

    for ni = 0; ni < aln.node_path.length(); ni = ni + 1 {
      let nid = aln.node_path[ni]
      let nd = vg.nodes[nid]
      let code = (nd.seg_idx << 1) | (if nd.is_rev { 1 } else { 0 })
      hash = mix64(hash, code.to_uint64())
    }
    for ci = 0; ci < aln.cigar.length(); ci = ci + 1 {
      let op = aln.cigar[ci]
      hash = mix64(hash, ((cigar_kind_code(op.kind) << 16) | op.len).to_uint64())
    }
  }

  // Verify mathematical integrity: every single read alignment re-scored identically to DP!
  if exact_verified_reads != queries.length() || inv_spanning_reads == 0 {
    abort("graph alignment verification failed")
  }

  hash = mix64(hash, exact_verified_reads.to_uint64())
  hash = mix64(hash, inv_spanning_reads.to_uint64())
  hash = mix64(hash, total_dp_cells)
  mix64(hash, total_score.to_uint64())
}
