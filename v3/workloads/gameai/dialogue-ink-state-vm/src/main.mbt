///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn run_playthrough(
  charm : Int,
  stealth : Int,
  lore : Int,
  gold : Int,
  persona_bias : Int,
  init_h : UInt64,
) -> UInt64 {
  let (knots, rules) = build_rpg_story()
  let vm = NarrativeVm::new(knots, rules)
  let ws = WorldState::new()
  ws.set_var("charm", charm)
  ws.set_var("stealth", stealth)
  ws.set_var("lore", lore)
  ws.set_var("gold", gold)
  ws.set_var("hp", 100)
  ws.set_var("trust", 2)

  let mut h = vm.run_dialogue("gate_arrival", ws, persona_bias, 32)
  h = fnv_mix(h, init_h)
  h = fnv_mix(h, ws.facts.digest())
  h = fnv_mix(h, ws.get_var("outcome").to_uint64())
  h = fnv_mix(h, ws.get_var("evidence").to_uint64())
  h = fnv_mix(h, ws.get_var("rep_council").to_int64().reinterpret_as_uint64())
  h = fnv_mix(h, ws.get_var("gold").to_int64().reinterpret_as_uint64())
  h = fnv_mix(h, ws.get_var("trust").to_int64().reinterpret_as_uint64())
  h = fnv_mix(h, ws.history.length().to_uint64())
  h
}

///|
pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL
  // 16 distinct RPG builds & choice biases exercising all branches, tunnels, and salience rules
  for i = 0; i < 16; i = i + 1 {
    let charm = 1 + (i % 4)
    let stealth = 1 + ((i >> 1) % 4)
    let lore = 1 + ((i >> 2) % 3)
    let gold = 10 + (i % 5) * 12
    h = run_playthrough(charm, stealth, lore, gold, i, h)
  }
  h
}
