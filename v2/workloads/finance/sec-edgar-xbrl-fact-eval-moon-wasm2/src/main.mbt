// ============================================================================
// SEC EDGAR XBRL Fact Evaluator Benchmark Entrypoint
// ============================================================================

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let mut z = h ^ v
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn hash_str(h0 : UInt64, s : String) -> UInt64 {
  let mut h = h0
  for i = 0; i < s.length(); i = i + 1 {
    h = fnv_mix(h, s[i].to_uint64())
  }
  h
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0x5842524C5F534543UL // "XBRL_SEC"
  let buf = Buffer(capacity=256)

  let tax = try build_us_gaap_taxonomy(false) catch {
    _ => abort("valid US-GAAP taxonomy failed")
  }
  h = fnv_mix(h, tax.topo_order.length().to_uint64())

  // Verify cyclic taxonomy rejection triggers CyclicLinkbase exception cleanly
  let cycle_caught : Bool = try {
    let _ = build_us_gaap_taxonomy(true)
    false
  } catch {
    CyclicLinkbase(msg) => {
      h = hash_str(h, msg)
      true
    }
    _ => false
  }
  if cycle_caught {
    h = fnv_mix(h, 0xC1C1E001UL)
  }

  let filings = get_edgar_filings()
  for round = 0; round < 3; round = round + 1 {
    for f_idx = 0; f_idx < filings.length(); f_idx = f_idx + 1 {
      try {
        let ev = eval_filing(tax, filings[f_idx])
        h = hash_str(h, ev.cik)
        h = fnv_mix(h, ev.rollup_checks.to_uint64())
        h = fnv_mix(h, (ev.assets * 100.0).to_int64().reinterpret_as_uint64())
        h = fnv_mix(h, (ev.liab_and_eq * 100.0).to_int64().reinterpret_as_uint64())
        h = fnv_mix(h, (ev.net_income * 100.0).to_int64().reinterpret_as_uint64())
        h = fnv_mix(h, (ev.segment_rev_sum * 100.0).to_int64().reinterpret_as_uint64())
        for k = 0; k < ev.kpis.length(); k = k + 1 {
          let q = (ev.kpis[k] * 10000.0).to_int64()
          h = fnv_mix(h, q.reinterpret_as_uint64())
          if round == 0 {
            buf.write_int64_le(q)
          }
        }
      } catch {
        InvalidJson(m) => {
          h = fnv_mix(h, 0xE101UL)
          h = hash_str(h, m)
        }
        MissingContext(c) => {
          h = fnv_mix(h, 0xE102UL)
          h = hash_str(h, c)
        }
        PeriodTypeMismatch(concept, ctx) => {
          h = fnv_mix(h, 0xE103UL)
          h = hash_str(h, concept)
          h = hash_str(h, ctx)
        }
        UnitMismatch(concept, ctx) => {
          h = fnv_mix(h, 0xE104UL)
          h = hash_str(h, concept)
          h = hash_str(h, ctx)
        }
        CyclicLinkbase(m) => {
          h = fnv_mix(h, 0xE105UL)
          h = hash_str(h, m)
        }
        RollupDiscrepancy(concept, rep, comp) => {
          h = fnv_mix(h, 0xE106UL)
          h = hash_str(h, concept)
          h = fnv_mix(h, rep.reinterpret_as_uint64())
          h = fnv_mix(h, comp.reinterpret_as_uint64())
        }
      }
    }
  }

  let bytes = buf.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    h = fnv_mix(h, bytes[i].to_uint64())
  }
  h
}
