fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quant_f64(v : Double, scale : Double) -> UInt64 {
  let s = v * scale
  let q = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  q.reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0xD1B54A32D192ED03UL }
  let mut h = 14695981039346656037UL

  // 1. 16-item RPG Boss Loot Table (heavily skewed weights)
  let boss_weights : Array[Double] = [
    4200.0, 3100.0, 2400.0, 1800.0,
    950.0, 720.0, 540.0, 410.0,
    180.0, 125.0, 88.0, 62.0,
    28.0, 14.0, 6.5, 1.5,
  ]
  let boss_table = AliasTable::build(boss_weights)
  let boss_counts = Array::make(16, 0)
  let n_boss = 80000
  for _i = 0; _i < n_boss; _i = _i + 1 {
    let idx = boss_table.sample(rng)
    boss_counts[idx] += 1
  }

  // Verify empirical frequencies match theoretical weights closely
  let mut max_err = 0.0
  for i = 0; i < 16; i = i + 1 {
    let expected_p = boss_weights[i] / boss_table.total_weight
    let actual_p = boss_counts[i].to_double() / n_boss.to_double()
    let diff = if actual_p > expected_p { actual_p - expected_p } else { expected_p - actual_p }
    if diff > max_err {
      max_err = diff
    }
    h = fnv1a_u64(h, boss_counts[i].to_uint64())
    h = fnv1a_u64(h, quant_f64(boss_table.prob[i], 100000.0))
    h = fnv1a_u64(h, boss_table.alias_idx[i].to_uint64())
  }
  if max_err > 0.015 {
    return 0xDEAD0001UL
  }

  // 2. 64-item Procedural Salvage Table
  let salvage_weights : Array[Double] = Array::make(64, 0.0)
  for i = 0; i < 64; i = i + 1 {
    let rank = (i + 1).to_double()
    salvage_weights[i] = 1000.0 / (rank * rank + 2.0) + (if (i % 7) == 0 { 15.0 } else { 0.0 })
  }
  let salvage_table = AliasTable::build(salvage_weights)
  let salvage_counts = Array::make(64, 0)
  for _i = 0; _i < 50000; _i = _i + 1 {
    let idx = salvage_table.sample(rng)
    salvage_counts[idx] += 1
  }
  for i = 0; i < 64; i = i + 1 {
    h = fnv1a_u64(h, salvage_counts[i].to_uint64())
  }

  // 3. Pity-Timer Banner Engine (0.6% base, soft pity @ 74 (+6%/pull), hard @ 90, 50/50 guarantee)
  let pity = PityEngine::new(0.006, 74, 0.06, 90)
  let sub_weights : Array[Double] = [620.0, 210.0, 110.0, 45.0, 15.0]
  let sub_table = AliasTable::build(sub_weights)
  let sub_counts = Array::make(5, 0)
  let mut consec_offbanner = 0
  let mut max_consec_offbanner = 0

  for _i = 0; _i < 24000; _i = _i + 1 {
    let res = pity.roll(sub_table, rng)
    if res == 0 {
      consec_offbanner = 0
    } else if res == 1 {
      consec_offbanner += 1
      if consec_offbanner > max_consec_offbanner {
        max_consec_offbanner = consec_offbanner
      }
    } else {
      sub_counts[res - 2] += 1
    }
  }

  if pity.max_drought > 90 || max_consec_offbanner > 1 {
    return 0xDEAD0002UL
  }
  // Effective mythic rate with soft+hard pity should be noticeably above 0.6% (~1.6%)
  let eff_rate = pity.mythic_hits.to_double() / pity.total_draws.to_double()
  if eff_rate < 0.012 || eff_rate > 0.025 {
    return 0xDEAD0003UL
  }

  h = fnv1a_u64(h, pity.mythic_hits.to_uint64())
  h = fnv1a_u64(h, pity.featured_hits.to_uint64())
  h = fnv1a_u64(h, pity.offbanner_hits.to_uint64())
  h = fnv1a_u64(h, pity.max_drought.to_uint64())
  h = fnv1a_u64(h, pity.pity_counter.to_uint64())
  for i = 0; i < 5; i = i + 1 {
    h = fnv1a_u64(h, sub_counts[i].to_uint64())
  }

  // 4. Hierarchical World-Drop Cascade (Tier Table -> Per-Tier Alias Table)
  let tier_weights : Array[Double] = [700.0, 220.0, 65.0, 15.0]
  let tier_table = AliasTable::build(tier_weights)
  let sub0 = AliasTable::build([50.0, 30.0, 20.0, 10.0])
  let sub1 = AliasTable::build([40.0, 35.0, 15.0, 10.0])
  let sub2 = AliasTable::build([60.0, 25.0, 10.0, 5.0])
  let sub3 = AliasTable::build([75.0, 15.0, 7.0, 3.0])
  let tier_tables = [sub0, sub1, sub2, sub3]
  let cascade_counts = Array::make(16, 0)
  for _i = 0; _i < 40000; _i = _i + 1 {
    let t = tier_table.sample(rng)
    let item = tier_tables[t].sample(rng)
    cascade_counts[t * 4 + item] += 1
  }
  for i = 0; i < 16; i = i + 1 {
    h = fnv1a_u64(h, cascade_counts[i].to_uint64())
  }

  h
}
