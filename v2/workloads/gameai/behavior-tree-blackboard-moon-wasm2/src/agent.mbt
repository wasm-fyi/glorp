///|
/// Condition IDs
const COND_LOW_HP : Int = 0
const COND_HAS_MEDKIT : Int = 1
const COND_ENEMY_VISIBLE : Int = 2
const COND_LOW_AMMO : Int = 3
const COND_IN_RANGE : Int = 4
const COND_IN_COVER : Int = 5
const COND_ALERT_ACTIVE : Int = 6
const COND_PATROL_READY : Int = 7

///|
/// Action IDs
const ACT_TAKE_COVER : Int = 0
const ACT_USE_MEDKIT : Int = 1
const ACT_RELOAD : Int = 2
const ACT_CALL_BACKUP : Int = 3
const ACT_FIRE_BURST : Int = 4
const ACT_FLANK_ADVANCE : Int = 5
const ACT_INVESTIGATE : Int = 6
const ACT_PATROL_STEP : Int = 7
const ACT_SENSE_SCAN : Int = 8

///|
pub fn build_guard_bt() -> Array[BtNode] {
  // Root ReactiveSelector:
  //   1) Survival branch: low HP & medkit -> take cover (timeout 10) -> heal
  //   2) Combat branch: Parallel(sense + reactive engagement)
  //      - Reload if low ammo (with cooldown)
  //      - Fire if enemy visible & in range
  //      - Otherwise flank advance
  //   3) Investigation branch: alert active -> investigate last known pos
  //   4) Patrol branch: repeater(4) patrol step
  compile_tree(
    SpecComposite(ReactiveSelector, [
      // 1. Survival
      SpecComposite(ReactiveSequence, [
        SpecLeaf(Condition(COND_LOW_HP)),
        SpecLeaf(Condition(COND_HAS_MEDKIT)),
        SpecComposite(MemSequence, [
          SpecComposite(Timeout(12), [SpecLeaf(Action(ACT_TAKE_COVER))]),
          SpecLeaf(Action(ACT_USE_MEDKIT)),
        ]),
      ]),
      // 2. Combat
      SpecComposite(ReactiveSequence, [
        SpecLeaf(Condition(COND_ENEMY_VISIBLE)),
        SpecComposite(Parallel(1, 2), [
          SpecComposite(Cooldown(18), [SpecLeaf(Action(ACT_CALL_BACKUP))]),
          SpecComposite(Succeeder, [SpecLeaf(Action(ACT_SENSE_SCAN))]),
        ]),
        SpecComposite(ReactiveSelector, [
          SpecComposite(ReactiveSequence, [
            SpecLeaf(Condition(COND_LOW_AMMO)),
            SpecComposite(Inverter, [SpecLeaf(Condition(COND_IN_COVER))]),
            SpecLeaf(Action(ACT_TAKE_COVER)),
          ]),
          SpecComposite(ReactiveSequence, [
            SpecLeaf(Condition(COND_LOW_AMMO)),
            SpecLeaf(Action(ACT_RELOAD)),
          ]),
          SpecComposite(ReactiveSequence, [
            SpecLeaf(Condition(COND_IN_RANGE)),
            SpecComposite(Cooldown(3), [SpecLeaf(Action(ACT_FIRE_BURST))]),
          ]),
          SpecLeaf(Action(ACT_FLANK_ADVANCE)),
        ]),
      ]),
      // 3. Investigate alert
      SpecComposite(ReactiveSequence, [
        SpecLeaf(Condition(COND_ALERT_ACTIVE)),
        SpecComposite(Timeout(24), [SpecLeaf(Action(ACT_INVESTIGATE))]),
      ]),
      // 4. Default patrol
      SpecComposite(ReactiveSequence, [
        SpecLeaf(Condition(COND_PATROL_READY)),
        SpecComposite(Repeater(4), [SpecLeaf(Action(ACT_PATROL_STEP))]),
      ]),
    ]),
  )
}

///|
pub fn eval_guard_cond(cid : Int, bb : Blackboard) -> Bool {
  if cid == COND_LOW_HP {
    bb.get_int("hp", 100) < 42
  } else if cid == COND_HAS_MEDKIT {
    bb.get_int("medkits", 0) > 0
  } else if cid == COND_ENEMY_VISIBLE {
    bb.get_bool("enemy_visible", false)
  } else if cid == COND_LOW_AMMO {
    bb.get_int("ammo", 0) <= 2
  } else if cid == COND_IN_RANGE {
    let (ax, ay) = bb.get_vec2("pos")
    let (ex, ey) = bb.get_vec2("enemy_pos")
    let dx = ex - ax
    let dy = ey - ay
    dx * dx + dy * dy <= 64.0
  } else if cid == COND_IN_COVER {
    bb.get_bool("in_cover", false)
  } else if cid == COND_ALERT_ACTIVE {
    bb.get_float("suspicion", 0.0) > 0.35
  } else if cid == COND_PATROL_READY {
    true
  } else {
    false
  }
}

///|
fn move_toward(
  ax : Double,
  ay : Double,
  tx : Double,
  ty : Double,
  speed : Double,
) -> (Double, Double, Double) {
  let dx = tx - ax
  let dy = ty - ay
  let d = @math.hypot(dx, dy)
  if d <= speed || d < 1.0e-6 {
    (tx, ty, 0.0)
  } else {
    let s = speed / d
    (ax + dx * s, ay + dy * s, d - speed)
  }
}

///|
pub fn exec_guard_action(aid : Int, bb : Blackboard) -> NodeStatus {
  if aid == ACT_TAKE_COVER {
    let (ax, ay) = bb.get_vec2("pos")
    let (cx, cy) = bb.get_vec2("cover_pos")
    let (nx, ny, rem) = move_toward(ax, ay, cx, cy, 0.65)
    bb.set_vec2("pos", nx, ny)
    if rem <= 0.2 {
      bb.set_bool("in_cover", true)
      Success
    } else {
      bb.set_bool("in_cover", false)
      Running
    }
  } else if aid == ACT_USE_MEDKIT {
    let kits = bb.get_int("medkits", 0)
    if kits <= 0 {
      return Failure
    }
    let hp = bb.get_int("hp", 100)
    let new_hp = if hp + 45 > 100 { 100 } else { hp + 45 }
    bb.set_int("hp", new_hp)
    bb.set_int("medkits", kits - 1)
    Success
  } else if aid == ACT_RELOAD {
    let prog = bb.get_int("reload_prog", 0) + 1
    if prog >= 3 {
      bb.set_int("reload_prog", 0)
      bb.set_int("ammo", 12)
      Success
    } else {
      bb.set_int("reload_prog", prog)
      Running
    }
  } else if aid == ACT_CALL_BACKUP {
    bb.set_bool("backup_called", true)
    bb.set_int("alerts_sent", bb.get_int("alerts_sent", 0) + 1)
    Success
  } else if aid == ACT_SENSE_SCAN {
    let (ax, ay) = bb.get_vec2("pos")
    let (ex, ey) = bb.get_vec2("enemy_pos")
    bb.set_vec2("last_known", ex, ey)
    let dist = @math.hypot(ex - ax, ey - ay)
    bb.set_float("enemy_dist", dist)
    Success
  } else if aid == ACT_FIRE_BURST {
    let ammo = bb.get_int("ammo", 0)
    if ammo <= 0 {
      return Failure
    }
    bb.set_int("ammo", ammo - 1)
    bb.set_int("shots_fired", bb.get_int("shots_fired", 0) + 1)
    bb.set_bool("in_cover", false)
    Success
  } else if aid == ACT_FLANK_ADVANCE {
    let (ax, ay) = bb.get_vec2("pos")
    let (ex, ey) = bb.get_vec2("enemy_pos")
    let flank_side = if bb.get_int("agent_id", 0) % 2 == 0 { 1.0 } else { -1.0 }
    let tx = ex + flank_side * 3.5
    let ty = ey - flank_side * 2.5
    let (nx, ny, rem) = move_toward(ax, ay, tx, ty, 0.55)
    bb.set_vec2("pos", nx, ny)
    bb.set_bool("in_cover", false)
    if rem <= 1.0 { Success } else { Running }
  } else if aid == ACT_INVESTIGATE {
    let (ax, ay) = bb.get_vec2("pos")
    let (lx, ly) = bb.get_vec2("last_known")
    let (nx, ny, rem) = move_toward(ax, ay, lx, ly, 0.45)
    bb.set_vec2("pos", nx, ny)
    let susp = bb.get_float("suspicion", 0.0) - 0.04
    bb.set_float("suspicion", if susp < 0.0 { 0.0 } else { susp })
    if rem <= 0.4 { Success } else { Running }
  } else if aid == ACT_PATROL_STEP {
    let wp = bb.get_int("wp_idx", 0)
    let base_x = bb.get_float("patrol_x", 10.0)
    let base_y = bb.get_float("patrol_y", 10.0)
    let angle = wp.to_double() * 1.5707963267948966
    let tx = base_x + 5.0 * @math.cos(angle)
    let ty = base_y + 5.0 * @math.sin(angle)
    let (ax, ay) = bb.get_vec2("pos")
    let (nx, ny, rem) = move_toward(ax, ay, tx, ty, 0.40)
    bb.set_vec2("pos", nx, ny)
    if rem <= 0.25 {
      bb.set_int("wp_idx", (wp + 1) % 4)
      Success
    } else {
      Running
    }
  } else {
    Failure
  }
}
