// ============================================================================
// K-mer Seeded Paired-End Exon Aligner & Base-Quality Likelihood Scorer
// ============================================================================

struct ReadLikelihoodRow {
  read_id : Int
  best_exon : Int
  allele_logliks : Array[Double] // log P(r1, r2 | allele_a), normalized relative to max
  compatible_alleles : Array[Int]
}

fn ln_f64(x : Double) -> Double {
  if x <= 0.0 {
    return -50.0
  }
  // Range reduction x = m * 2^e with m in [0.70710678, 1.41421356]
  let mut m = x
  let mut e = 0
  while m > 1.4142135623730951 {
    m = m * 0.5
    e = e + 1
  }
  while m < 0.7071067811865476 {
    m = m * 2.0
    e = e - 1
  }
  // ln(m) = 2 * (y + y^3/3 + y^5/5 + y^7/7 + y^9/9) where y = (m-1)/(m+1)
  let y = (m - 1.0) / (m + 1.0)
  let y2 = y * y
  let term = y *
    (
      2.0 +
      y2 * (0.6666666666666666 + y2 * (0.4 + y2 * (0.2857142857142857 + y2 * 0.2222222222222222)))
    )
  term + e.to_double() * 0.6931471805599453
}

fn exp_f64(x : Double) -> Double {
  if x < -45.0 {
    return 0.0
  }
  if x > 45.0 {
    return 3.4934271057485095e19
  }
  let inv_ln2 = 1.4426950408889634
  let k_float = x * inv_ln2
  let k = if k_float >= 0.0 {
    (k_float + 0.5).to_int()
  } else {
    (k_float - 0.5).to_int()
  }
  let r = x - k.to_double() * 0.6931471805599453
  // 7th-order Taylor polynomial for exp(r) on |r| <= 0.35
  let mut p = 1.0 +
    r *
      (
        1.0 +
        r *
          (
            0.5 +
            r *
              (
                0.16666666666666666 +
                r *
                  (
                    0.041666666666666664 +
                    r * (0.008333333333333333 + r * 0.001388888888888889)
                  )
              )
          )
      )
  let mut shift = k
  while shift > 0 {
    p = p * 2.0
    shift = shift - 1
  }
  while shift < 0 {
    p = p * 0.5
    shift = shift + 1
  }
  p
}

/// Precomputed Phred log(1 - eps) and log(eps / 3) lookup for Q in 0..45
fn build_phred_tables() -> (Array[Double], Array[Double]) {
  let log_match : Array[Double] = Array::make(46, 0.0)
  let log_mis : Array[Double] = Array::make(46, 0.0)
  for q = 0; q < 46; q = q + 1 {
    // eps = 10^(-Q/10) = exp(-Q * ln(10)/10)
    let eps = exp_f64(-q.to_double() * 0.23025850929940458)
    let clamped = if eps > 0.75 { 0.75 } else { eps }
    log_match[q] = ln_f64(1.0 - clamped)
    log_mis[q] = ln_f64(clamped / 3.0)
  }
  (log_match, log_mis)
}

fn score_mate_at(
  mate : Bytes,
  qual : Bytes,
  exon : Bytes,
  off : Int,
  log_match : Array[Double],
  log_mis : Array[Double],
) -> Double {
  let rlen = mate.length()
  let mut ll = 0.0
  let mut mismatches = 0
  for i = 0; i < rlen; i = i + 1 {
    let q = qual[i].to_int()
    let qi = if q > 45 { 45 } else if q < 2 { 2 } else { q }
    if mate[i] == exon[off + i] {
      ll = ll + log_match[qi]
    } else {
      ll = ll + log_mis[qi]
      mismatches = mismatches + 1
      if mismatches > 8 {
        return -1.0e9
      }
    }
  }
  ll
}

fn best_mate_loglik(
  mate : Bytes,
  qual : Bytes,
  exon : Bytes,
  log_match : Array[Double],
  log_mis : Array[Double],
) -> (Double, Int) {
  let rlen = mate.length()
  let limit = exon.length() - rlen
  let mut best = -1.0e9
  let mut best_off = 0
  for off = 0; off <= limit; off = off + 1 {
    let s = score_mate_at(mate, qual, exon, off, log_match, log_mis)
    if s > best {
      best = s
      best_off = off
    }
  }
  (best, best_off)
}

fn collect_kmer_candidates(
  mate : Bytes,
  seed_map : @hashmap.HashMap[Int, Array[Int]],
  votes : Array[Int],
) -> Unit {
  let limit = mate.length() - 9
  for p = 0; p <= limit; p = p + 6 {
    let km = encode_kmer9(mate, p)
    match seed_map.get(km) {
      Some(arr) => {
        for i = 0; i < arr.length(); i = i + 1 {
          let aid = arr[i]
          votes[aid] = votes[aid] + 1
        }
      }
      None => ()
    }
  }
}

/// Align all paired-end reads belonging to `panel` against its Exon 2/3/4 trie seeds
/// and build the per-read allele log-likelihood compatibility matrix.
fn align_locus_reads(
  panel : HlaLocusPanel,
  bundle : LocusTrieBundle,
  reads : Array[PairedRead],
  log_match : Array[Double],
  log_mis : Array[Double],
) -> Array[ReadLikelihoodRow] {
  let n_alleles = panel.alleles.length()
  let rows : Array[ReadLikelihoodRow] = Array::new(capacity=160)

  for ri = 0; ri < reads.length(); ri = ri + 1 {
    let rd = reads[ri]
    if rd.true_locus != panel.locus_id {
      continue
    }
    let r2_rc = revcomp_bytes(rd.r2)
    let q2_rev_buf = @buffer.Buffer(capacity=rd.q2.length())
    for i = rd.q2.length() - 1; i >= 0; i = i - 1 {
      q2_rev_buf.write_byte(rd.q2[i])
    }
    let q2_rc = q2_rev_buf.to_bytes()

    // Select best-matching exon via k-mer seed hit density
    let mut best_exon = 2
    let mut best_votes_total = -1
    let best_votes : Array[Int] = Array::make(n_alleles, 0)

    for ex_idx = 0; ex_idx < 3; ex_idx = ex_idx + 1 {
      let votes : Array[Int] = Array::make(n_alleles, 0)
      let seeds = bundle.tries[ex_idx].kmer_seeds
      collect_kmer_candidates(rd.r1, seeds, votes)
      collect_kmer_candidates(r2_rc, seeds, votes)
      let mut total = 0
      for a = 0; a < n_alleles; a = a + 1 {
        total = total + votes[a]
      }
      if total > best_votes_total {
        best_votes_total = total
        best_exon = ex_idx + 2
        for a = 0; a < n_alleles; a = a + 1 {
          best_votes[a] = votes[a]
        }
      }
    }

    let logliks : Array[Double] = Array::make(n_alleles, -60.0)
    let mut max_ll = -1.0e9

    // Find max vote threshold so we score all plausible seeded alleles
    let mut max_v = 0
    for a = 0; a < n_alleles; a = a + 1 {
      if best_votes[a] > max_v {
        max_v = best_votes[a]
      }
    }
    let min_v = if max_v >= 4 { max_v / 3 } else { 0 }

    for a = 0; a < n_alleles; a = a + 1 {
      if best_votes[a] < min_v {
        continue
      }
      let al = panel.alleles[a]
      let exon_seq = if best_exon == 2 {
        al.exon2
      } else if best_exon == 3 {
        al.exon3
      } else {
        al.exon4
      }
      let (ll1, off1) = best_mate_loglik(
        rd.r1, rd.q1, exon_seq, log_match, log_mis,
      )
      let (ll2, off2) = best_mate_loglik(
        r2_rc, q2_rc, exon_seq, log_match, log_mis,
      )
      // Insert-size concordance bonus when R2 is downstream of R1
      let insert_ok = off2 >= off1 && off2 - off1 <= 40
      let pair_ll = ll1 + ll2 + (if insert_ok { 0.0 } else { -8.0 })
      logliks[a] = pair_ll
      if pair_ll > max_ll {
        max_ll = pair_ll
      }
    }

    let compat : Array[Int] = Array::new(capacity=8)
    for a = 0; a < n_alleles; a = a + 1 {
      let rel = logliks[a] - max_ll
      logliks[a] = rel
      if rel >= -12.0 {
        compat.push(a)
      }
    }

    rows.push({
      read_id: rd.id,
      best_exon,
      allele_logliks: logliks,
      compatible_alleles: compat,
    })
  }

  rows
}
