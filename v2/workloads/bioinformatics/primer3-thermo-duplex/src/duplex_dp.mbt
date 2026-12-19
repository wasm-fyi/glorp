pub struct PrimerThermoResult {
  tm_celsius : Double
  gc_pct : Double
  dg_37 : Double
  hairpin_dg : Double
  self_dimer_dg : Double
  end3_dimer_dg : Double
}

pub struct PairThermoResult {
  fwd : PrimerThermoResult
  rev : PrimerThermoResult
  hetero_dimer_dg : Double
  hetero_end3_dg : Double
  tm_diff : Double
  penalty_score : Double
}

fn is_self_complementary(seq : Array[Int]) -> Bool {
  let n = seq.length()
  for i = 0; i < n; i = i + 1 {
    if seq[i] + seq[n - 1 - i] != 3 {
      return false
    }
  }
  true
}

/// Salt-adjusted SantaLucia melting temperature (Tm) & duplex dG_37.
/// na_mm: monovalent Na+/K+ (mM), mg_mm: Mg2+ (mM), dntp_mm: dNTPs (mM), primer_nm: oligo conc (nM).
pub fn calc_oligo_tm(
  seq : Array[Int],
  na_mm : Double,
  mg_mm : Double,
  dntp_mm : Double,
  primer_nm : Double
) -> (Double, Double, Double) {
  let n = seq.length()
  let mut dh = 0.2 // Initiation G/C baseline (2 ends * 0.1)
  let mut ds = -5.6 // Initiation G/C baseline (2 ends * -2.8)

  let mut gc_count = 0
  for i = 0; i < n; i = i + 1 {
    if seq[i] == 1 || seq[i] == 2 {
      gc_count = gc_count + 1
    }
  }

  // Terminal A/T penalties
  if seq[0] == 0 || seq[0] == 3 {
    dh = dh + 2.3
    ds = ds + 4.1
  }
  if seq[n - 1] == 0 || seq[n - 1] == 3 {
    dh = dh + 2.3
    ds = ds + 4.1
  }

  // Nearest-neighbor stack sums
  for i = 0; i + 1 < n; i = i + 1 {
    dh = dh + nn_dh(seq[i], seq[i + 1])
    ds = ds + nn_ds(seq[i], seq[i + 1])
  }

  let self_comp = is_self_complementary(seq)
  if self_comp {
    ds = ds - 1.4
  }

  // Effective divalent-adjusted monovalent salt concentration (Ahsen / Owczarzy)
  let free_mg = if mg_mm > dntp_mm { mg_mm - dntp_mm } else { 0.0 }
  let na_eq_molar = (na_mm + 120.0 * free_mg.sqrt()) / 1000.0
  let safe_na = if na_eq_molar > 1.0e-5 { na_eq_molar } else { 1.0e-5 }
  let ds_salt = ds + 0.368 * (n - 1).to_double() * @math.ln(safe_na)

  let ct = primer_nm * 1.0e-9
  let conc_term = if self_comp { ct } else { ct / 4.0 }
  let r_gas = 1.9872
  let tm_k = (dh * 1000.0) / (ds_salt + r_gas * @math.ln(conc_term))
  let tm_c = tm_k - 273.15
  let dg_37 = dh - 310.15 * (ds_salt / 1000.0)
  let gc_pct = (gc_count.to_double() * 100.0) / n.to_double()
  (tm_c, dg_37, gc_pct)
}

/// Hairpin secondary-structure DP returning minimum folding free energy dG_37 (kcal/mol).
pub fn calc_hairpin_dg(seq : Array[Int], temp_k : Double) -> Double {
  let n = seq.length()
  // dp[i * n + j] = minimum dG of hairpin/stem closed by (i, j) with i < j
  let inf_dg = 1000.0
  let dp : Array[Double] = Array::make(n * n, inf_dg)
  let mut min_dg = 0.0

  for span = 4; span < n; span = span + 1 {
    for i = 0; i + span < n; i = i + 1 {
      let j = i + span
      if !is_wc_pair(seq[i], seq[j]) {
        continue
      }
      let loop_len = j - i - 1
      let mut best = hairpin_loop_dg(loop_len, temp_k)

      // Terminal closing bonus if adjacent interior pair is also WC
      if i + 1 < j - 1 && is_wc_pair(seq[i + 1], seq[j - 1]) {
        let inner = dp[(i + 1) * n + (j - 1)]
        if inner < inf_dg {
          let stack = nn_dg(seq[i], seq[i + 1], temp_k)
          let cand = inner + stack
          if cand < best {
            best = cand
          }
        }
      }

      // Single internal mismatch or 1-nt bulge inside stem
      if i + 2 < j - 2 && is_wc_pair(seq[i + 2], seq[j - 2]) {
        let inner2 = dp[(i + 2) * n + (j - 2)]
        if inner2 < inf_dg {
          let cand = inner2 + mismatch_dg(seq[i + 1], seq[j - 1])
          if cand < best {
            best = cand
          }
        }
      }
      if i + 2 < j - 1 && is_wc_pair(seq[i + 2], seq[j - 1]) {
        let inner_b1 = dp[(i + 2) * n + (j - 1)]
        if inner_b1 < inf_dg {
          let cand = inner_b1 + 2.8
          if cand < best {
            best = cand
          }
        }
      }
      if i + 1 < j - 2 && is_wc_pair(seq[i + 1], seq[j - 2]) {
        let inner_b2 = dp[(i + 1) * n + (j - 2)]
        if inner_b2 < inf_dg {
          let cand = inner_b2 + 2.8
          if cand < best {
            best = cand
          }
        }
      }

      dp[i * n + j] = best
      if best < min_dg {
        min_dg = best
      }
    }
  }
  min_dg
}

/// Thermodynamic local dimer DP between seqA (5'->3') and seqB (5'->3', reversed internally to 3'->5').
/// Returns (overall_min_dG, 3prime_anchored_min_dG).
pub fn calc_duplex_dimer_dg(
  seq_a : Array[Int],
  seq_b : Array[Int],
  temp_k : Double
) -> (Double, Double) {
  let m = seq_a.length()
  let n = seq_b.length()
  // Align seq_a[0..m-1] (5'->3') against rev_b[0..n-1] (3'->5')
  let rev_b : Array[Int] = Array::make(n, 0)
  for j = 0; j < n; j = j + 1 {
    rev_b[j] = seq_b[n - 1 - j]
  }

  let inf_dg = 1000.0
  let dp : Array[Double] = Array::make(m * n, inf_dg)
  let init_pen = 1.96 // BIMOLECULAR initiation penalty at 37C

  let mut min_any = 0.0
  let mut min_end3 = 0.0

  for i = 0; i < m; i = i + 1 {
    for j = 0; j < n; j = j + 1 {
      let wc = is_wc_pair(seq_a[i], rev_b[j])
      if !wc {
        continue
      }
      // Option 1: nucleate a new duplex at (i, j)
      let mut best = init_pen
      // Option 2: extend WC stack from (i-1, j-1)
      if i > 0 && j > 0 {
        let prev = dp[(i - 1) * n + (j - 1)]
        if prev < inf_dg {
          let stack = if is_wc_pair(seq_a[i - 1], rev_b[j - 1]) {
            nn_dg(seq_a[i - 1], seq_a[i], temp_k)
          } else {
            mismatch_dg(seq_a[i - 1], rev_b[j - 1])
          }
          let cand = prev + stack
          if cand < best {
            best = cand
          }
        }
      }
      // Option 3: 1-nt bulge on either strand
      if i > 1 && j > 0 {
        let prev_bi = dp[(i - 2) * n + (j - 1)]
        if prev_bi < inf_dg {
          let cand = prev_bi + 2.9
          if cand < best {
            best = cand
          }
        }
      }
      if i > 0 && j > 1 {
        let prev_bj = dp[(i - 1) * n + (j - 2)]
        if prev_bj < inf_dg {
          let cand = prev_bj + 2.9
          if cand < best {
            best = cand
          }
        }
      }
      // Option 4: single internal mismatch (i-2, j-2)
      if i > 1 && j > 1 && is_wc_pair(seq_a[i - 2], rev_b[j - 2]) {
        let prev_mm = dp[(i - 2) * n + (j - 2)]
        if prev_mm < inf_dg {
          let cand = prev_mm + mismatch_dg(seq_a[i - 1], rev_b[j - 1]) - 0.6
          if cand < best {
            best = cand
          }
        }
      }

      dp[i * n + j] = best
      if best < min_any {
        min_any = best
      }
      // 3'-end extendable dimer: i is near 3' of seq_a (i >= m - 2) OR j == 0 (3' of seq_b)
      if (i >= m - 2 || j <= 1) && best < min_end3 {
        min_end3 = best
      }
    }
  }

  (min_any, min_end3)
}

pub fn eval_primer(seq : Array[Int]) -> PrimerThermoResult {
  let temp_k = 310.15
  let (tm_c, dg_37, gc_pct) = calc_oligo_tm(seq, 50.0, 1.5, 0.2, 250.0)
  let hairpin_dg = calc_hairpin_dg(seq, temp_k)
  let (self_dimer_dg, end3_dimer_dg) = calc_duplex_dimer_dg(seq, seq, temp_k)
  { tm_celsius: tm_c, gc_pct, dg_37, hairpin_dg, self_dimer_dg, end3_dimer_dg }
}

pub fn eval_primer_pair(fwd_seq : Array[Int], rev_seq : Array[Int]) -> PairThermoResult {
  let fwd = eval_primer(fwd_seq)
  let rev = eval_primer(rev_seq)
  let (hetero_dimer_dg, hetero_end3_dg) = calc_duplex_dimer_dg(fwd_seq, rev_seq, 310.15)
  let tm_diff = if fwd.tm_celsius >= rev.tm_celsius {
    fwd.tm_celsius - rev.tm_celsius
  } else {
    rev.tm_celsius - fwd.tm_celsius
  }

  // Primer3-style composite penalty score (lower is better)
  let target_tm = 60.0
  let mut pen = tm_diff * 1.5
  let df = fwd.tm_celsius - target_tm
  let dr = rev.tm_celsius - target_tm
  pen = pen + (if df >= 0.0 { df } else { -df }) + (if dr >= 0.0 { dr } else { -dr })
  if fwd.hairpin_dg < -2.0 {
    pen = pen + (-2.0 - fwd.hairpin_dg) * 2.5
  }
  if rev.hairpin_dg < -2.0 {
    pen = pen + (-2.0 - rev.hairpin_dg) * 2.5
  }
  if fwd.end3_dimer_dg < -3.0 {
    pen = pen + (-3.0 - fwd.end3_dimer_dg) * 4.0
  }
  if rev.end3_dimer_dg < -3.0 {
    pen = pen + (-3.0 - rev.end3_dimer_dg) * 4.0
  }
  if hetero_end3_dg < -3.0 {
    pen = pen + (-3.0 - hetero_end3_dg) * 4.0
  }
  if hetero_dimer_dg < -5.0 {
    pen = pen + (-5.0 - hetero_dimer_dg) * 2.0
  }

  { fwd, rev, hetero_dimer_dg, hetero_end3_dg, tm_diff, penalty_score: pen }
}
