///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn run_squad_scenario(seed : Int, ticks : Int, init_hash : UInt64) -> UInt64 {
  let num_agents = 6
  let bbs : Array[Blackboard] = []
  let rts : Array[BtRuntime] = []
  let tree = build_guard_bt()

  for i = 0; i < num_agents; i = i + 1 {
    let bb = Blackboard::new()
    let px = 4.0 + i.to_double() * 3.5
    let py = 5.0 + ((i + seed) % 3).to_double() * 4.5
    bb.set_int("agent_id", i)
    bb.set_int("hp", 85 + (i % 3) * 5)
    bb.set_int("medkits", 1 + (i % 2))
    bb.set_int("ammo", 6 + (i % 4) * 2)
    bb.set_vec2("pos", px, py)
    bb.set_vec2("cover_pos", px - 2.0, py - 1.5)
    bb.set_float("patrol_x", px + 2.0)
    bb.set_float("patrol_y", py + 1.0)
    bb.set_vec2("last_known", 12.0, 12.0)
    bb.set_float("suspicion", 0.0)
    bb.set_bool("enemy_visible", false)
    bb.set_bool("in_cover", false)
    bbs.push(bb)
    rts.push(BtRuntime::new(tree))
  }

  let mut h = init_hash
  for t = 0; t < ticks; t = t + 1 {
    // Move deterministic intruder through patrol sector
    let angle = (t + seed * 17).to_double() * 0.045
    let ex = 12.0 + 7.5 * @math.cos(angle)
    let ey = 11.0 + 6.0 * @math.sin(angle * 1.3)

    let mut team_alert = false
    for i = 0; i < num_agents; i = i + 1 {
      let bb = bbs[i]
      bb.set_vec2("enemy_pos", ex, ey)
      let (ax, ay) = bb.get_vec2("pos")
      let dist = @math.hypot(ex - ax, ey - ay)
      let vis = dist < 10.5
      bb.set_bool("enemy_visible", vis)
      if vis {
        let s = bb.get_float("suspicion", 0.0) + 0.18
        bb.set_float("suspicion", if s > 1.0 { 1.0 } else { s })
        bb.set_vec2("last_known", ex, ey)
      }
      // Periodic intruder return fire damages exposed guards
      if vis && !bb.get_bool("in_cover", false) && (t + i) % 19 == 0 {
        let hp = bb.get_int("hp", 100) - 18
        bb.set_int("hp", if hp < 10 { 10 } else { hp })
      }
      let st = rts[i].tick(bb, eval_guard_cond, exec_guard_action)
      if bb.get_bool("backup_called", false) {
        team_alert = true
      }
      let code : UInt64 = match st {
        Success => 1UL
        Failure => 2UL
        Running => 3UL
      }
      h = fnv_mix(h, code)
    }

    if team_alert {
      for i = 0; i < num_agents; i = i + 1 {
        let bb = bbs[i]
        if bb.get_float("suspicion", 0.0) < 0.6 {
          bb.set_float("suspicion", 0.6)
          bb.set_vec2("last_known", ex, ey)
        }
        bb.set_bool("backup_called", false)
      }
    }
  }

  for i = 0; i < num_agents; i = i + 1 {
    let bb = bbs[i]
    let (px, py) = bb.get_vec2("pos")
    let qx = (px * 1000.0).to_int64().reinterpret_as_uint64()
    let qy = (py * 1000.0).to_int64().reinterpret_as_uint64()
    h = fnv_mix(h, qx)
    h = fnv_mix(h, qy)
    h = fnv_mix(h, bb.get_int("hp", 0).to_uint64())
    h = fnv_mix(h, bb.get_int("shots_fired", 0).to_uint64())
    h = fnv_mix(h, bb.get_int("alerts_sent", 0).to_uint64())
    h = fnv_mix(h, bb.writes.to_uint64())
  }
  h
}

///|
pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL
  h = run_squad_scenario(1, 320, h)
  h = run_squad_scenario(2, 320, h)
  h = run_squad_scenario(3, 320, h)
  h
}
