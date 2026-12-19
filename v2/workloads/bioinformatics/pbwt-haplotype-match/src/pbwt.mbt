pub struct SetMaxMatch {
  hap_a : Int
  hap_b : Int
  start_site : Int
  end_site : Int
}

pub struct PbwtSummary {
  set_max_count : Int
  long_match_count : Int
  max_len : Int
  matches_sample : Array[SetMaxMatch]
  final_prefix : Array[Int]
  final_div : Array[Int]
}

/// Runs Durbin's PBWT Algorithms 2, 3, and 4 across all SNP sites.
pub fn run_pbwt(panel : SnpPanel, min_set_max_len : Int, min_long_len : Int) -> PbwtSummary {
  let m = panel.num_haps
  let n = panel.num_sites

  // Prefix array `a` and divergence array `d`
  let a : Array[Int] = Array::make(m, 0)
  let d : Array[Int] = Array::make(m, 0)
  for i = 0; i < m; i = i + 1 {
    a[i] = i
    d[i] = 0
  }

  // Scratch buffers for O(M) radix split at each site
  let a0 : Array[Int] = Array::make(m, 0)
  let a1 : Array[Int] = Array::make(m, 0)
  let d0 : Array[Int] = Array::make(m, 0)
  let d1 : Array[Int] = Array::make(m, 0)

  let mut set_max_count = 0
  let mut long_match_count = 0
  let mut max_len = 0
  let matches_sample : Array[SetMaxMatch] = []

  for k = 0; k < n; k = k + 1 {
    let site_off = k * m
    // Algorithm 2: Build prefix & divergence arrays for prefix [0..k]
    let mut u = 0
    let mut v = 0
    let mut p = k + 1
    let mut q = k + 1

    for i = 0; i < m; i = i + 1 {
      let hap = a[i]
      let div_i = d[i]
      if div_i > p {
        p = div_i
      }
      if div_i > q {
        q = div_i
      }
      if panel.alleles[site_off + hap] == 0 {
        a0[u] = hap
        d0[u] = p
        u = u + 1
        p = 0
      } else {
        a1[v] = hap
        d1[v] = q
        v = v + 1
        q = 0
      }
    }

    // Concatenate 0-bucket followed by 1-bucket into `a` and `d`
    for i = 0; i < u; i = i + 1 {
      a[i] = a0[i]
      d[i] = d0[i]
    }
    for j = 0; j < v; j = j + 1 {
      a[u + j] = a1[j]
      d[u + j] = d1[j]
    }

    // Algorithm 3: Count long matches ending at site `k` (cannot extend at k+1)
    let long_thresh = k + 1 - min_long_len
    let mut c0 = 0
    let mut c1 = 0
    for i = 0; i < m; i = i + 1 {
      if d[i] > long_thresh {
        if c0 > 0 && c1 > 0 {
          long_match_count = long_match_count + c0 * c1
        }
        c0 = 0
        c1 = 0
      }
      if k + 1 == n {
        c0 = c0 + 1
      } else {
        let next_allele = panel.alleles[(k + 1) * m + a[i]]
        if next_allele == 0 {
          c0 = c0 + 1
        } else {
          c1 = c1 + 1
        }
      }
    }
    if k + 1 == n {
      if c0 > 1 {
        long_match_count = long_match_count + (c0 * (c0 - 1)) / 2
      }
    } else if c0 > 0 && c1 > 0 {
      long_match_count = long_match_count + c0 * c1
    }

    // Algorithm 4: Report all set-maximal matches ending at site `k`
    for i = 0; i < m; i = i + 1 {
      let d_up = if i > 0 { d[i] } else { k + 1 }
      let d_dn = if i + 1 < m { d[i + 1] } else { k + 1 }
      let m_start = if d_up < d_dn { d_up } else { d_dn }
      let match_len = k + 1 - m_start
      if match_len < min_set_max_len {
        continue
      }

      // Expand block [lo..hi] of all haplotypes sharing >= [m_start..k] with a[i]
      let mut lo = i
      while lo > 0 && d[lo] <= m_start {
        lo = lo - 1
      }
      let mut hi = i
      while hi + 1 < m && d[hi + 1] <= m_start {
        hi = hi + 1
      }

      // Set-maximal for a[i] at site k iff NO j != i in [lo..hi] extends to k+1
      let mut can_extend = false
      if k + 1 < n {
        let next_off = (k + 1) * m
        let ai_next = panel.alleles[next_off + a[i]]
        for j = lo; j <= hi; j = j + 1 {
          if j != i && panel.alleles[next_off + a[j]] == ai_next {
            can_extend = true
            break
          }
        }
      }

      if !can_extend {
        for j = lo; j <= hi; j = j + 1 {
          if j != i {
            set_max_count = set_max_count + 1
            if match_len > max_len {
              max_len = match_len
            }
            if matches_sample.length() < 64 {
              matches_sample.push({
                hap_a: a[i],
                hap_b: a[j],
                start_site: m_start,
                end_site: k,
              })
            }
          }
        }
      }
    }
  }

  {
    set_max_count,
    long_match_count,
    max_len,
    matches_sample,
    final_prefix: a,
    final_div: d,
  }
}

/// Independent brute-force verification that a reported SetMaxMatch truly matches
/// over [start_site..end_site] and cannot be extended on either side.
pub fn verify_set_max_match(panel : SnpPanel, m_item : SetMaxMatch) -> Bool {
  let m = panel.num_haps
  for k = m_item.start_site; k <= m_item.end_site; k = k + 1 {
    if panel.alleles[k * m + m_item.hap_a] != panel.alleles[k * m + m_item.hap_b] {
      return false
    }
  }
  if m_item.start_site > 0 {
    let prev_k = m_item.start_site - 1
    if panel.alleles[prev_k * m + m_item.hap_a] == panel.alleles[prev_k * m + m_item.hap_b] {
      return false
    }
  }
  if m_item.end_site + 1 < panel.num_sites {
    let next_k = m_item.end_site + 1
    if panel.alleles[next_k * m + m_item.hap_a] == panel.alleles[next_k * m + m_item.hap_b] {
      return false
    }
  }
  true
}
