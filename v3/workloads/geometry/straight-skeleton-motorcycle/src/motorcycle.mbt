pub struct Motorcycle {
  id : Int
  origin : Vec2
  vel : Vec2
  mut crash_time : Double
  mut crash_pt : Vec2
  mut crashed : Bool
}

pub struct MEvent {
  time : Double
  m_idx : Int
  target_m : Int // -1 if wall crash
  pt : Vec2
}

pub impl Eq for MEvent with equal(self, other) {
  self.time == other.time && self.m_idx == other.m_idx && self.target_m == other.target_m
}

// Min-heap order via reversed comparison
pub impl Compare for MEvent with compare(self, other) {
  if self.time < other.time {
    1
  } else if self.time > other.time {
    -1
  } else if self.m_idx < other.m_idx {
    1
  } else if self.m_idx > other.m_idx {
    -1
  } else {
    0
  }
}

pub struct MotorcycleGraph {
  motorcycles : Array[Motorcycle]
  wall_segments : Array[(Vec2, Vec2)]
}

pub fn build_motorcycle_graph(
  rings : Array[Array[Vec2]],
) -> MotorcycleGraph {
  let motorcycles : Array[Motorcycle] = []
  let walls : Array[(Vec2, Vec2)] = []

  for r = 0; r < rings.length(); r = r + 1 {
    let ring = rings[r]
    let n = ring.length()
    for i = 0; i < n; i = i + 1 {
      let a = ring[i]
      let b = ring[(i + 1) % n]
      walls.push((a, b))
    }
    for i = 0; i < n; i = i + 1 {
      let prev_p = ring[(i + n - 1) % n]
      let cur_p = ring[i]
      let next_p = ring[(i + 1) % n]
      let d0 = cur_p.sub(prev_p).norm()
      let d1 = next_p.sub(cur_p).norm()
      let (vel, is_reflex) = compute_bisector(d0, d1)
      if is_reflex {
        motorcycles.push({
          id: motorcycles.length(),
          origin: cur_p,
          vel,
          crash_time: 1.0e18,
          crash_pt: cur_p,
          crashed: false,
        })
      }
    }
  }

  let pq : @priority_queue.PriorityQueue[MEvent] = @priority_queue.from_array([],
  )
  let m_count = motorcycles.length()

  // Motorcycle vs boundary walls
  for i = 0; i < m_count; i = i + 1 {
    let m = motorcycles[i]
    for w = 0; w < walls.length(); w = w + 1 {
      let (wa, wb) = walls[w]
      // Skip walls adjacent to motorcycle origin
      if m.origin.sub(wa).len2() < 1.0e-12 ||
        m.origin.sub(wb).len2() < 1.0e-12 {
        continue
      }
      match intersect_ray_segment(m.origin, m.vel, wa, wb) {
        Some((t, _alpha)) =>
          pq.push({
            time: t,
            m_idx: i,
            target_m: -1,
            pt: m.origin.add(m.vel.scale(t)),
          })
        None => ()
      }
    }
  }

  // Motorcycle vs motorcycle ray crossings (whoever arrives later crashes)
  for i = 0; i < m_count; i = i + 1 {
    let mi = motorcycles[i]
    for j = i + 1; j < m_count; j = j + 1 {
      let mj = motorcycles[j]
      match intersect_rays(mi.origin, mi.vel, mj.origin, mj.vel) {
        Some((ti, tj)) =>
          if ti > 1.0e-8 && tj > 1.0e-8 {
            if ti > tj + 1.0e-9 {
              pq.push({
                time: ti,
                m_idx: i,
                target_m: j,
                pt: mi.origin.add(mi.vel.scale(ti)),
              })
            } else if tj > ti + 1.0e-9 {
              pq.push({
                time: tj,
                m_idx: j,
                target_m: i,
                pt: mj.origin.add(mj.vel.scale(tj)),
              })
            } else {
              let pt = mi.origin.add(mi.vel.scale(ti))
              pq.push({ time: ti, m_idx: i, target_m: j, pt })
              pq.push({ time: tj, m_idx: j, target_m: i, pt })
            }
          }
        None => ()
      }
    }
  }

  while !pq.is_empty() {
    let ev = match pq.pop() {
      Some(e) => e
      None => break
    }
    let m = motorcycles[ev.m_idx]
    if m.crashed {
      continue
    }
    if ev.target_m >= 0 {
      let tm = motorcycles[ev.target_m]
      // Target motorcycle trace only blocks if target survived at least up to intersection
      let t_arrive_target = ev.pt.sub(tm.origin).dot(tm.vel) / tm.vel.len2()
      if tm.crashed && tm.crash_time < t_arrive_target - 1.0e-7 {
        continue
      }
    }
    m.crashed = true
    m.crash_time = ev.time
    m.crash_pt = ev.pt
  }

  { motorcycles, wall_segments: walls }
}
