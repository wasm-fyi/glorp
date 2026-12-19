fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

pub fn benchmark() -> UInt64 {
  let panel = build_biobank_panel(0x5042_5754_0001_2026UL, 160, 288)
  let summary = run_pbwt(panel, 18, 28)

  if summary.set_max_count < 40 || summary.max_len < 36 {
    return 0xDEAD0001UL
  }

  // Verify every sampled set-maximal match directly against raw SNP allele matrix
  for i = 0; i < summary.matches_sample.length(); i = i + 1 {
    if !verify_set_max_match(panel, summary.matches_sample[i]) {
      return 0xDEAD0002UL | i.to_uint64()
    }
  }

  let mut h = 14695981039346656037UL
  h = fnv1a_u64(h, summary.set_max_count.to_uint64())
  h = fnv1a_u64(h, summary.long_match_count.to_uint64())
  h = fnv1a_u64(h, summary.max_len.to_uint64())

  for i = 0; i < summary.matches_sample.length(); i = i + 1 {
    let m = summary.matches_sample[i]
    h = fnv1a_u64(h, m.hap_a.to_uint64())
    h = fnv1a_u64(h, m.hap_b.to_uint64())
    h = fnv1a_u64(h, m.start_site.to_uint64())
    h = fnv1a_u64(h, m.end_site.to_uint64())
  }

  for i = 0; i < summary.final_prefix.length(); i = i + 1 {
    h = fnv1a_u64(h, summary.final_prefix[i].to_uint64())
    h = fnv1a_u64(h, summary.final_div[i].to_uint64())
  }

  h
}
