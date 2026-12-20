///|
pub(all) enum Task {
  Primitive(Int, Int, Int)
  Compound(Int, Int, Int)
}

///|
// Fact bit constants
pub let f_scouted : UInt64 = 1UL << 0
pub let f_bridge_ok : UInt64 = 1UL << 1
pub let f_river_fordable : UInt64 = 1UL << 2
pub let f_ram_forged : UInt64 = 1UL << 3
pub let f_fire_arrows : UInt64 = 1UL << 4
pub let f_gate_open : UInt64 = 1UL << 5
pub let f_mage_down : UInt64 = 1UL << 6
pub let f_keep_held : UInt64 = 1UL << 7
pub let f_key_found : UInt64 = 1UL << 8
pub let f_alarm_off : UInt64 = 1UL << 9
pub let f_gen_sabotaged : UInt64 = 1UL << 10
pub let f_extracted : UInt64 = 1UL << 11
pub let f_vip_healed : UInt64 = 1UL << 12
pub let f_vip_escorted : UInt64 = 1UL << 13
pub let f_flare_lit : UInt64 = 1UL << 14
pub let f_barracks_up : UInt64 = 1UL << 15
pub let f_vanguard_ready : UInt64 = 1UL << 16
pub let f_convoy_safe : UInt64 = 1UL << 17
pub let f_vent_open : UInt64 = 1UL << 18
pub let f_stealth_broken : UInt64 = 1UL << 19
pub let f_charge_planted : UInt64 = 1UL << 20
pub let f_arcane_ward : UInt64 = 1UL << 21
pub let f_night_cover : UInt64 = 1UL << 22
pub let f_lockpick_kit : UInt64 = 1UL << 23

// Resource indices
pub let r_gold : Int = 0
pub let r_wood : Int = 1
pub let r_iron : Int = 2
pub let r_mana : Int = 3
pub let r_stamina : Int = 4
pub let r_ammo : Int = 5
pub let r_supplies : Int = 6
pub let r_morale : Int = 7

// Operator IDs
pub let op_move : Int = 1
pub let op_scout : Int = 2
pub let op_gather_wood : Int = 3
pub let op_mine_iron : Int = 4
pub let op_forge_ram : Int = 5
pub let op_craft_fire_arrows : Int = 6
pub let op_repair_bridge : Int = 7
pub let op_ford_river : Int = 8
pub let op_breach_gate_ram : Int = 9
pub let op_pick_side_gate : Int = 10
pub let op_suppress_mage : Int = 11
pub let op_dispel_ward : Int = 12
pub let op_assault_keep : Int = 13
pub let op_heal_vip : Int = 14
pub let op_escort_vip : Int = 15
pub let op_craft_flare : Int = 16
pub let op_extract_chopper : Int = 17
pub let op_build_barracks : Int = 18
pub let op_train_vanguard : Int = 19
pub let op_secure_convoy : Int = 20
pub let op_find_keycard : Int = 21
pub let op_cut_alarm : Int = 22
pub let op_crawl_vent : Int = 23
pub let op_sabotage_gen : Int = 24
pub let op_plant_charge : Int = 25
pub let op_rest_camp : Int = 26

// Compound Task IDs
pub let ct_siege_fortress : Int = 100
pub let ct_acquire_breach_gear : Int = 101
pub let ct_cross_approach : Int = 102
pub let ct_breach_outer_wall : Int = 103
pub let ct_neutralize_defenses : Int = 104
pub let ct_rescue_vip : Int = 105
pub let ct_prepare_logistics : Int = 106
pub let ct_infiltrate_compound : Int = 107
pub let ct_bypass_security : Int = 108
pub let ct_navigate_to : Int = 109
pub let ct_resupply_field : Int = 110

///|
pub(all) struct WorldState {
  mut facts : UInt64
  mut agent_loc : Int
  mut vip_loc : Int
  resources : FixedArray[Int]
  zone_threat : FixedArray[Int]
  mut step_count : Int
}

///|
pub fn WorldState::new(
  facts : UInt64,
  agent_loc : Int,
  vip_loc : Int,
  res : Array[Int],
  threats : Array[Int],
) -> WorldState {
  let r = FixedArray::make(8, 0)
  for i = 0; i < 8 && i < res.length(); i = i + 1 {
    r[i] = res[i]
  }
  let z = FixedArray::make(12, 0)
  for i = 0; i < 12 && i < threats.length(); i = i + 1 {
    z[i] = threats[i]
  }
  { facts, agent_loc, vip_loc, resources: r, zone_threat: z, step_count: 0 }
}

///|
pub fn WorldState::clone(self : WorldState) -> WorldState {
  let r = FixedArray::make(8, 0)
  for i = 0; i < 8; i = i + 1 {
    r[i] = self.resources[i]
  }
  let z = FixedArray::make(12, 0)
  for i = 0; i < 12; i = i + 1 {
    z[i] = self.zone_threat[i]
  }
  {
    facts: self.facts,
    agent_loc: self.agent_loc,
    vip_loc: self.vip_loc,
    resources: r,
    zone_threat: z,
    step_count: self.step_count,
  }
}

///|
pub fn WorldState::has_facts(self : WorldState, req : UInt64) -> Bool {
  (self.facts & req) == req
}

///|
pub fn WorldState::lacks_facts(self : WorldState, forbid : UInt64) -> Bool {
  (self.facts & forbid) == 0UL
}

///|
pub(all) struct OperatorDef {
  id : Int
  req_facts : UInt64
  forbid_facts : UInt64
  req_loc : Int
  res_idx : Int
  res_cost : Int
  res2_idx : Int
  res2_cost : Int
  add_facts : UInt64
  del_facts : UInt64
  move_to : Int
  gain_idx : Int
  gain_amt : Int
  threat_zone : Int
  threat_delta : Int
  cost : Int
}

///|
pub(all) struct MethodDef {
  compound_id : Int
  method_id : Int
  priority : Int
  req_facts : UInt64
  forbid_facts : UInt64
  req_res_idx : Int
  req_res_min : Int
  max_threat_zone : Int
  max_threat_val : Int
  subtasks : Array[Task]
}

///|
pub(all) struct HtnLibrary {
  ops : @hashmap.HashMap[Int, OperatorDef]
  methods : @hashmap.HashMap[Int, Array[MethodDef]]
  adj : Array[Array[Int]]
}

///|
fn make_op(
  id : Int,
  req_facts~ : UInt64 = 0UL,
  forbid_facts~ : UInt64 = 0UL,
  req_loc~ : Int = -1,
  res_idx~ : Int = -1,
  res_cost~ : Int = 0,
  res2_idx~ : Int = -1,
  res2_cost~ : Int = 0,
  add_facts~ : UInt64 = 0UL,
  del_facts~ : UInt64 = 0UL,
  move_to~ : Int = -1,
  gain_idx~ : Int = -1,
  gain_amt~ : Int = 0,
  threat_zone~ : Int = -1,
  threat_delta~ : Int = 0,
  cost~ : Int = 10,
) -> OperatorDef {
  {
    id,
    req_facts,
    forbid_facts,
    req_loc,
    res_idx,
    res_cost,
    res2_idx,
    res2_cost,
    add_facts,
    del_facts,
    move_to,
    gain_idx,
    gain_amt,
    threat_zone,
    threat_delta,
    cost,
  }
}

///|
fn make_method(
  compound_id : Int,
  method_id : Int,
  priority : Int,
  subtasks : Array[Task],
  req_facts~ : UInt64 = 0UL,
  forbid_facts~ : UInt64 = 0UL,
  req_res_idx~ : Int = -1,
  req_res_min~ : Int = 0,
  max_threat_zone~ : Int = -1,
  max_threat_val~ : Int = 999,
) -> MethodDef {
  {
    compound_id,
    method_id,
    priority,
    req_facts,
    forbid_facts,
    req_res_idx,
    req_res_min,
    max_threat_zone,
    max_threat_val,
    subtasks,
  }
}

///|
pub fn HtnLibrary::build_tactical_domain() -> HtnLibrary {
  let ops : @hashmap.HashMap[Int, OperatorDef] = @hashmap.new()
  let add_op = fn(op : OperatorDef) { ops[op.id] = op }

  add_op(make_op(op_move, res_idx=r_stamina, res_cost=3, cost=5))
  add_op(
    make_op(
      op_scout,
      res_idx=r_stamina,
      res_cost=4,
      add_facts=f_scouted,
      threat_zone=4,
      threat_delta=-15,
      cost=8,
    ),
  )
  add_op(
    make_op(
      op_gather_wood,
      res_idx=r_stamina,
      res_cost=5,
      gain_idx=r_wood,
      gain_amt=25,
      cost=10,
    ),
  )
  add_op(
    make_op(
      op_mine_iron,
      res_idx=r_stamina,
      res_cost=6,
      gain_idx=r_iron,
      gain_amt=20,
      cost=12,
    ),
  )
  add_op(
    make_op(
      op_forge_ram,
      res_idx=r_wood,
      res_cost=20,
      res2_idx=r_iron,
      res2_cost=15,
      add_facts=f_ram_forged,
      cost=16,
    ),
  )
  add_op(
    make_op(
      op_craft_fire_arrows,
      res_idx=r_wood,
      res_cost=10,
      res2_idx=r_mana,
      res2_cost=10,
      add_facts=f_fire_arrows,
      gain_idx=r_ammo,
      gain_amt=12,
      cost=14,
    ),
  )
  add_op(
    make_op(
      op_repair_bridge,
      res_idx=r_wood,
      res_cost=15,
      res2_idx=r_stamina,
      res2_cost=6,
      add_facts=f_bridge_ok,
      move_to=3,
      cost=14,
    ),
  )
  add_op(
    make_op(
      op_ford_river,
      req_facts=f_river_fordable,
      res_idx=r_stamina,
      res_cost=12,
      res2_idx=r_supplies,
      res2_cost=4,
      move_to=3,
      cost=18,
    ),
  )
  add_op(
    make_op(
      op_breach_gate_ram,
      req_facts=f_ram_forged,
      res_idx=r_stamina,
      res_cost=8,
      add_facts=f_gate_open,
      move_to=5,
      threat_zone=5,
      threat_delta=10,
      cost=15,
    ),
  )
  add_op(
    make_op(
      op_pick_side_gate,
      req_facts=f_lockpick_kit | f_night_cover,
      forbid_facts=f_stealth_broken,
      res_idx=r_stamina,
      res_cost=6,
      add_facts=f_gate_open,
      move_to=5,
      cost=11,
    ),
  )
  add_op(
    make_op(
      op_suppress_mage,
      req_facts=f_fire_arrows | f_scouted,
      res_idx=r_ammo,
      res_cost=6,
      add_facts=f_mage_down,
      threat_zone=6,
      threat_delta=-35,
      cost=14,
    ),
  )
  add_op(
    make_op(
      op_dispel_ward,
      req_facts=f_arcane_ward,
      res_idx=r_mana,
      res_cost=20,
      del_facts=f_arcane_ward,
      add_facts=f_mage_down,
      cost=18,
    ),
  )
  add_op(
    make_op(
      op_assault_keep,
      req_facts=f_gate_open | f_mage_down,
      res_idx=r_morale,
      res_cost=10,
      res2_idx=r_stamina,
      res2_cost=8,
      add_facts=f_keep_held,
      move_to=7,
      cost=20,
    ),
  )
  add_op(
    make_op(
      op_heal_vip,
      res_idx=r_supplies,
      res_cost=8,
      res2_idx=r_mana,
      res2_cost=6,
      add_facts=f_vip_healed,
      cost=12,
    ),
  )
  add_op(
    make_op(
      op_escort_vip,
      req_facts=f_vip_healed,
      res_idx=r_stamina,
      res_cost=10,
      add_facts=f_vip_escorted,
      move_to=9,
      cost=15,
    ),
  )
  add_op(
    make_op(
      op_craft_flare,
      res_idx=r_ammo,
      res_cost=4,
      res2_idx=r_wood,
      res2_cost=4,
      add_facts=f_flare_lit,
      cost=9,
    ),
  )
  add_op(
    make_op(
      op_extract_chopper,
      req_facts=f_vip_escorted | f_flare_lit,
      res_idx=r_stamina,
      res_cost=4,
      add_facts=f_extracted,
      move_to=10,
      cost=10,
    ),
  )
  add_op(
    make_op(
      op_build_barracks,
      res_idx=r_wood,
      res_cost=25,
      res2_idx=r_gold,
      res2_cost=30,
      add_facts=f_barracks_up,
      cost=22,
    ),
  )
  add_op(
    make_op(
      op_train_vanguard,
      req_facts=f_barracks_up,
      res_idx=r_gold,
      res_cost=20,
      res2_idx=r_iron,
      res2_cost=15,
      add_facts=f_vanguard_ready,
      gain_idx=r_morale,
      gain_amt=20,
      cost=18,
    ),
  )
  add_op(
    make_op(
      op_secure_convoy,
      req_facts=f_vanguard_ready | f_scouted,
      res_idx=r_supplies,
      res_cost=5,
      add_facts=f_convoy_safe,
      gain_idx=r_gold,
      gain_amt=40,
      cost=16,
    ),
  )
  add_op(
    make_op(
      op_find_keycard,
      req_facts=f_scouted,
      res_idx=r_stamina,
      res_cost=5,
      add_facts=f_key_found,
      cost=12,
    ),
  )
  add_op(
    make_op(
      op_cut_alarm,
      req_facts=f_key_found,
      forbid_facts=f_stealth_broken,
      res_idx=r_stamina,
      res_cost=4,
      add_facts=f_alarm_off,
      cost=10,
    ),
  )
  add_op(
    make_op(
      op_crawl_vent,
      req_facts=f_vent_open,
      res_idx=r_stamina,
      res_cost=10,
      add_facts=f_alarm_off,
      move_to=6,
      cost=15,
    ),
  )
  add_op(
    make_op(
      op_sabotage_gen,
      req_facts=f_alarm_off,
      res_idx=r_stamina,
      res_cost=6,
      add_facts=f_gen_sabotaged,
      cost=14,
    ),
  )
  add_op(
    make_op(
      op_plant_charge,
      req_facts=f_gen_sabotaged,
      res_idx=r_ammo,
      res_cost=5,
      add_facts=f_charge_planted,
      cost=12,
    ),
  )
  add_op(
    make_op(
      op_rest_camp,
      res_idx=r_supplies,
      res_cost=6,
      gain_idx=r_stamina,
      gain_amt=30,
      cost=8,
    ),
  )

  let methods : @hashmap.HashMap[Int, Array[MethodDef]] = @hashmap.new()
  let add_method = fn(m : MethodDef) {
    match methods.get(m.compound_id) {
      Some(arr) => arr.push(m)
      None => methods[m.compound_id] = [m]
    }
  }

  // Compound 100: Siege Fortress
  // Method 1 (stealthy side gate, lower cost, fails if no night_cover or stealth broken)
  add_method(
    make_method(ct_siege_fortress, 1, 10, [
      Task::Compound(ct_cross_approach, 0, 0),
      Task::Primitive(op_pick_side_gate, 0, 0),
      Task::Primitive(op_scout, 4, 0),
      Task::Compound(ct_neutralize_defenses, 0, 0),
      Task::Primitive(op_assault_keep, 0, 0),
    ], req_facts=f_night_cover),
  )
  // Method 2 (full siege engineering fallback)
  add_method(
    make_method(ct_siege_fortress, 2, 20, [
      Task::Compound(ct_acquire_breach_gear, 0, 0),
      Task::Compound(ct_cross_approach, 0, 0),
      Task::Compound(ct_breach_outer_wall, 0, 0),
      Task::Compound(ct_neutralize_defenses, 0, 0),
      Task::Primitive(op_assault_keep, 0, 0),
    ]),
  )

  // Compound 101: Acquire breach gear (either use stockpiles or gather & craft)
  add_method(
    make_method(
      ct_acquire_breach_gear,
      3,
      10,
      [
        Task::Primitive(op_forge_ram, 0, 0),
        Task::Primitive(op_craft_fire_arrows, 0, 0),
      ],
      req_res_idx=r_wood,
      req_res_min=30,
    ),
  )
  add_method(
    make_method(ct_acquire_breach_gear, 4, 25, [
      Task::Primitive(op_gather_wood, 0, 0),
      Task::Primitive(op_gather_wood, 0, 0),
      Task::Primitive(op_mine_iron, 0, 0),
      Task::Primitive(op_forge_ram, 0, 0),
      Task::Primitive(op_craft_fire_arrows, 0, 0),
    ]),
  )

  // Compound 102: Cross approach (bridge if intact/repairable, else ford river)
  add_method(
    make_method(
      ct_cross_approach,
      5,
      10,
      [Task::Compound(ct_navigate_to, 3, 0)],
      req_facts=f_bridge_ok,
    ),
  )
  add_method(
    make_method(
      ct_cross_approach,
      6,
      15,
      [
        Task::Compound(ct_navigate_to, 2, 0),
        Task::Primitive(op_repair_bridge, 0, 0),
      ],
      req_res_idx=r_wood,
      req_res_min=15,
    ),
  )
  add_method(
    make_method(
      ct_cross_approach,
      7,
      30,
      [
        Task::Compound(ct_navigate_to, 2, 0),
        Task::Primitive(op_ford_river, 0, 0),
      ],
      req_facts=f_river_fordable,
    ),
  )

  // Compound 103: Breach outer wall
  add_method(
    make_method(
      ct_breach_outer_wall,
      8,
      10,
      [Task::Primitive(op_pick_side_gate, 0, 0)],
      req_facts=f_lockpick_kit | f_night_cover,
      forbid_facts=f_stealth_broken,
    ),
  )
  add_method(
    make_method(ct_breach_outer_wall, 9, 20, [
      Task::Primitive(op_scout, 4, 0),
      Task::Primitive(op_breach_gate_ram, 0, 0),
    ]),
  )

  // Compound 104: Neutralize tower defenses
  add_method(
    make_method(
      ct_neutralize_defenses,
      10,
      10,
      [Task::Primitive(op_suppress_mage, 0, 0)],
      req_facts=f_fire_arrows,
      forbid_facts=f_arcane_ward,
    ),
  )
  add_method(
    make_method(
      ct_neutralize_defenses,
      11,
      20,
      [
        Task::Primitive(op_dispel_ward, 0, 0),
        Task::Primitive(op_suppress_mage, 0, 0),
      ],
      req_facts=f_arcane_ward,
      req_res_idx=r_mana,
      req_res_min=20,
    ),
  )
  add_method(
    make_method(ct_neutralize_defenses, 12, 30, [
      Task::Primitive(op_craft_fire_arrows, 0, 0),
      Task::Primitive(op_suppress_mage, 0, 0),
    ]),
  )

  // Compound 105: Rescue VIP & extract
  add_method(
    make_method(ct_rescue_vip, 13, 10, [
      Task::Compound(ct_cross_approach, 0, 0),
      Task::Compound(ct_navigate_to, 8, 0),
      Task::Primitive(op_heal_vip, 0, 0),
      Task::Compound(ct_resupply_field, 0, 0),
      Task::Primitive(op_escort_vip, 0, 0),
      Task::Primitive(op_craft_flare, 0, 0),
      Task::Primitive(op_extract_chopper, 0, 0),
    ]),
  )

  // Compound 106: Prepare logistics & convoy
  add_method(
    make_method(
      ct_prepare_logistics,
      14,
      10,
      [
        Task::Primitive(op_scout, 1, 0),
        Task::Primitive(op_build_barracks, 0, 0),
        Task::Primitive(op_train_vanguard, 0, 0),
        Task::Primitive(op_secure_convoy, 0, 0),
      ],
      req_res_idx=r_wood,
      req_res_min=25,
    ),
  )
  add_method(
    make_method(ct_prepare_logistics, 15, 20, [
      Task::Primitive(op_gather_wood, 0, 0),
      Task::Primitive(op_mine_iron, 0, 0),
      Task::Primitive(op_scout, 1, 0),
      Task::Primitive(op_build_barracks, 0, 0),
      Task::Primitive(op_train_vanguard, 0, 0),
      Task::Primitive(op_secure_convoy, 0, 0),
    ]),
  )

  // Compound 107: Infiltrate compound
  add_method(
    make_method(ct_infiltrate_compound, 16, 10, [
      Task::Primitive(op_scout, 2, 0),
      Task::Compound(ct_bypass_security, 0, 0),
      Task::Primitive(op_sabotage_gen, 0, 0),
      Task::Primitive(op_plant_charge, 0, 0),
      Task::Compound(ct_navigate_to, 10, 0),
    ]),
  )

  // Compound 108: Bypass security (keycard vs vent)
  add_method(
    make_method(
      ct_bypass_security,
      17,
      10,
      [
        Task::Primitive(op_find_keycard, 0, 0),
        Task::Primitive(op_cut_alarm, 0, 0),
      ],
      forbid_facts=f_stealth_broken,
    ),
  )
  add_method(
    make_method(
      ct_bypass_security,
      18,
      25,
      [Task::Primitive(op_crawl_vent, 0, 0)],
      req_facts=f_vent_open,
    ),
  )

  // Compound 109: Navigate to target node (BFS expansion inserted at planning time via special handling or multi-hop)
  add_method(
    make_method(ct_navigate_to, 19, 10, []),
  )

  // Compound 110: Resupply in field if stamina low, or skip if sufficient
  add_method(
    make_method(
      ct_resupply_field,
      20,
      10,
      [],
      req_res_idx=r_stamina,
      req_res_min=20,
    ),
  )
  add_method(
    make_method(ct_resupply_field, 21, 20, [
      Task::Primitive(op_rest_camp, 0, 0),
    ]),
  )

  // Graph of 11 tactical nodes (0..10)
  let adj : Array[Array[Int]] = [
    [1, 2], // 0: Base Camp
    [0, 2, 4], // 1: Watchtower
    [0, 1, 3], // 2: Riverbank
    [2, 4, 5], // 3: Far Shore
    [1, 3, 5, 6], // 4: Outer Road
    [3, 4, 6, 7], // 5: Gatehouse
    [4, 5, 7, 8], // 6: Courtyard / Generator
    [5, 6, 8], // 7: Inner Keep
    [6, 7, 9], // 8: Infirmary / Cell
    [8, 10], // 9: Ridge Trail
    [9], // 10: Extraction LZ
  ]

  { ops, methods, adj }
}
