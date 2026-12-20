///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn fold_plan(h0 : UInt64, res : PlanResult) -> UInt64 {
  let mut h = h0
  h = fnv_mix(h, if res.success { 1UL } else { 0UL })
  h = fnv_mix(h, res.total_cost.to_uint64())
  h = fnv_mix(h, res.backtracks.to_uint64())
  h = fnv_mix(h, res.expansions.to_uint64())
  h = fnv_mix(h, res.steps.length().to_uint64())
  for i = 0; i < res.steps.length(); i = i + 1 {
    let s = res.steps[i]
    h = fnv_mix(h, s.op_id.to_uint64())
    h = fnv_mix(h, s.arg0.to_uint64())
    h = fnv_mix(h, s.cost.to_uint64())
  }
  h = fnv_mix(h, res.final_state.facts)
  h = fnv_mix(h, res.final_state.agent_loc.to_uint64())
  for i = 0; i < 8; i = i + 1 {
    h = fnv_mix(h, res.final_state.resources[i].to_uint64())
  }
  h
}

///|
pub fn benchmark() -> UInt64 {
  let lib = HtnLibrary::build_tactical_domain()
  let mut digest = 14695981039346656037UL

  // Scenario 1: Siege Fortress where stealth method 1 is enabled by night_cover
  // yet lacks lockpick_kit -> triggers backtracking to full siege engineering!
  let s1 = WorldState::new(
    f_night_cover | f_arcane_ward | f_river_fordable,
    0,
    8,
    [80, 15, 10, 40, 80, 10, 30, 50],
    [0, 10, 20, 30, 45, 50, 75, 40, 20, 10, 5, 0],
  )
  let r1 = lib.plan(s1, [Task::Compound(ct_siege_fortress, 0, 0)])
  digest = fold_plan(digest, r1)

  // Scenario 2: Siege Fortress with lockpick_kit + night_cover (stealth path succeeds directly)
  let s2 = WorldState::new(
    f_night_cover | f_lockpick_kit | f_bridge_ok,
    0,
    8,
    [50, 20, 15, 30, 60, 15, 25, 45],
    [0, 5, 10, 10, 20, 30, 40, 25, 10, 5, 0, 0],
  )
  let r2 = lib.plan(s2, [Task::Compound(ct_siege_fortress, 0, 0)])
  digest = fold_plan(digest, r2)

  // Scenario 3: VIP Rescue & Extraction across broken bridge with river ford fallback
  let s3 = WorldState::new(
    f_river_fordable,
    0,
    8,
    [40, 8, 5, 25, 65, 12, 30, 40],
    [0, 10, 15, 25, 20, 15, 10, 10, 15, 10, 5, 0],
  )
  let r3 = lib.plan(s3, [Task::Compound(ct_rescue_vip, 0, 0)])
  digest = fold_plan(digest, r3)

  // Scenario 4: Logistics & Convoy + Stealth Sabotage (alarm-cut fails when stealth broken -> vent backtrack)
  let s4 = WorldState::new(
    f_stealth_broken | f_vent_open | f_bridge_ok,
    0,
    8,
    [100, 10, 5, 20, 75, 20, 35, 40],
    [0, 10, 10, 15, 20, 25, 30, 20, 10, 5, 0, 0],
  )
  let r4 = lib.plan(
    s4,
    [
      Task::Compound(ct_prepare_logistics, 0, 0),
      Task::Compound(ct_infiltrate_compound, 0, 0),
    ],
  )
  digest = fold_plan(digest, r4)

  // Scenario 5: Dynamic replanning! Mid-execution disruption collapses bridge & breaks stealth
  let mid_state = r1.final_state.clone()
  mid_state.facts = (mid_state.facts & f_bridge_ok.lnot()) |
    f_river_fordable |
    f_vent_open
  mid_state.agent_loc = 1
  mid_state.resources[r_stamina] += 35
  mid_state.resources[r_supplies] += 20
  let r5 = lib.plan(
    mid_state,
    [
      Task::Compound(ct_rescue_vip, 0, 0),
      Task::Compound(ct_infiltrate_compound, 0, 0),
    ],
  )
  digest = fold_plan(digest, r5)

  // Scenario 6: Parameterized multi-seed stress sweep across resource/flag combinations
  for seed = 0; seed < 12; seed = seed + 1 {
    let mut flags = f_river_fordable | f_vent_open
    if (seed & 1) != 0 {
      flags = flags | f_bridge_ok
    }
    if (seed & 2) != 0 {
      flags = flags | f_night_cover | f_lockpick_kit
    }
    if (seed & 4) != 0 {
      flags = flags | f_arcane_ward
    }
    if (seed & 8) != 0 {
      flags = flags | f_stealth_broken
    }
    let st = WorldState::new(
      flags,
      seed % 3,
      8,
      [60 + seed * 5, 12 + seed * 3, 10 + seed * 2, 35, 70, 14, 30, 45],
      [0, 10, 15, 20, 30, 35, 45, 25, 15, 10, 5, 0],
    )
    let r = lib.plan(
      st,
      [
        Task::Compound(ct_siege_fortress, 0, 0),
        Task::Compound(ct_rescue_vip, 0, 0),
      ],
    )
    digest = fold_plan(digest, r)
  }

  digest
}
