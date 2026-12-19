// ============================================================================
// Broadphase Physics Simulation Driving Incremental Fat-BVH Updates & Queries
// ============================================================================

pub struct Body {
  id : Int
  mut proxy_id : Int
  mut pos : Vec3
  mut vel : Vec3
  half : Vec3
  mass : Double
  active : Bool
}

pub struct SimStats {
  scenario_id : Int
  tree_height : Int
  node_count : Int
  rotations : Int
  reinsertions : Int
  overlap_pairs : Int
  ray_hits : Int
  total_surface_area : Double
  energy_sum : Double
  pos_sum : Double
}

fn lcg_next(seed : UInt64) -> UInt64 {
  seed * 6364136223846793005UL + 1442695040888963407UL
}

fn rand_unit(seed : UInt64) -> (UInt64, Double) {
  let next = lcg_next(seed)
  let bits = ((next >> 11) & 0x1FFFFFFFFFFFFFUL).reinterpret_as_int64().to_double()
  let u = bits / 9007199254740992.0
  (next, u)
}

fn body_tight_aabb(b : Body) -> Aabb {
  Aabb::from_center_half(b.pos, b.half)
}

pub fn run_broadphase_scenario(
  scenario_id : Int,
  num_bodies : Int,
  steps : Int,
  fat_margin : Double,
  disp_mult : Double,
  seed_in : UInt64,
) -> SimStats {
  let tree = BvhTree::new(fat_margin, disp_mult)
  let bodies : Array[Body] = []
  let mut seed = seed_in
  let box_lim = 24.0

  for i = 0; i < num_bodies; i = i + 1 {
    let (s1, rx) = rand_unit(seed)
    let (s2, ry) = rand_unit(s1)
    let (s3, rz) = rand_unit(s2)
    let (s4, vx) = rand_unit(s3)
    let (s5, vy) = rand_unit(s4)
    let (s6, vz) = rand_unit(s5)
    let (s7, hs) = rand_unit(s6)
    seed = s7

    let pos = Vec3::new(
      (rx - 0.5) * 2.0 * (box_lim - 2.0),
      (ry - 0.5) * 2.0 * (box_lim - 2.0),
      (rz - 0.5) * 2.0 * (box_lim - 2.0),
    )
    let speed_scale = if i % 7 == 0 { 14.0 } else { 4.5 }
    let vel = Vec3::new(
      (vx - 0.5) * speed_scale,
      (vy - 0.5) * speed_scale,
      (vz - 0.5) * speed_scale,
    )
    let h = 0.35 + hs * 0.65
    let half = Vec3::new(h, h * (0.8 + 0.3 * rx), h * (0.75 + 0.4 * ry))
    let body : Body = {
      id: i,
      proxy_id: -1,
      pos,
      vel,
      half,
      mass: 8.0 * half.x * half.y * half.z,
      active: true,
    }
    let pid = tree.create_proxy(body_tight_aabb(body), i)
    body.proxy_id = pid
    bodies.push(body)
  }

  let dt = 0.025
  let mut total_pairs = 0
  let mut total_ray_hits = 0
  let moved_queue : @deque.Deque[Int] = @deque.from_array([])

  for step = 0; step < steps; step = step + 1 {
    // 1. Continuous integration + incremental fat-AABB proxy movement
    for i = 0; i < bodies.length(); i = i + 1 {
      let b = bodies[i]
      if !b.active {
        continue
      }
      // Central swirling attractor + gravity-like pull
      let r2 = b.pos.dot(b.pos) + 4.0
      let pull = -12.0 / r2
      b.vel = Vec3::new(
        b.vel.x + (b.pos.x * pull - b.pos.z * 0.25) * dt,
        b.vel.y + (b.pos.y * pull) * dt,
        b.vel.z + (b.pos.z * pull + b.pos.x * 0.25) * dt,
      )
      let disp = b.vel.scale(dt)
      b.pos = b.pos.add(disp)

      // Elastic arena boundary bounce
      if b.pos.x - b.half.x < -box_lim {
        b.pos = Vec3::new(-box_lim + b.half.x, b.pos.y, b.pos.z)
        b.vel = Vec3::new(-b.vel.x * 0.92, b.vel.y, b.vel.z)
      } else if b.pos.x + b.half.x > box_lim {
        b.pos = Vec3::new(box_lim - b.half.x, b.pos.y, b.pos.z)
        b.vel = Vec3::new(-b.vel.x * 0.92, b.vel.y, b.vel.z)
      }
      if b.pos.y - b.half.y < -box_lim {
        b.pos = Vec3::new(b.pos.x, -box_lim + b.half.y, b.pos.z)
        b.vel = Vec3::new(b.vel.x, -b.vel.y * 0.92, b.vel.z)
      } else if b.pos.y + b.half.y > box_lim {
        b.pos = Vec3::new(b.pos.x, box_lim - b.half.y, b.pos.z)
        b.vel = Vec3::new(b.vel.x, -b.vel.y * 0.92, b.vel.z)
      }
      if b.pos.z - b.half.z < -box_lim {
        b.pos = Vec3::new(b.pos.x, b.pos.y, -box_lim + b.half.z)
        b.vel = Vec3::new(b.vel.x, b.vel.y, -b.vel.z * 0.92)
      } else if b.pos.z + b.half.z > box_lim {
        b.pos = Vec3::new(b.pos.x, b.pos.y, box_lim - b.half.z)
        b.vel = Vec3::new(b.vel.x, b.vel.y, -b.vel.z * 0.92)
      }

      if tree.move_proxy(b.proxy_id, body_tight_aabb(b), disp) {
        moved_queue.push_back(i)
      }
    }

    // 2. Periodic proxy churn (remove & re-create) to exercise tree compaction
    if step % 15 == 7 {
      let idx = (step * 17) % bodies.length()
      let b = bodies[idx]
      if b.active {
        tree.destroy_proxy(b.proxy_id)
        let (s1, rx) = rand_unit(seed)
        let (s2, ry) = rand_unit(s1)
        let (s3, rz) = rand_unit(s2)
        seed = s3
        b.pos = Vec3::new(
          (rx - 0.5) * 18.0,
          (ry - 0.5) * 18.0,
          (rz - 0.5) * 18.0,
        )
        b.proxy_id = tree.create_proxy(body_tight_aabb(b), b.id)
        moved_queue.push_back(idx)
      }
    }

    // 3. Broadphase overlap pair detection on moved bodies + elastic impulse
    let seen_pairs : @hashmap.HashMap[UInt64, Bool] = @hashmap.from_array([])
    while !moved_queue.is_empty() {
      let i = match moved_queue.pop_front() {
        None => break
        Some(v) => v
      }
      let bi = bodies[i]
      let fat_i = tree.get_fat_aabb(bi.proxy_id)
      tree.query_aabb(fat_i, fn(_nid, j) {
        if j != i {
          let lo = if i < j { i } else { j }
          let hi = if i < j { j } else { i }
          let key = (lo.to_uint64() << 32) | hi.to_uint64()
          if !seen_pairs.contains(key) {
            seen_pairs.set(key, true)
            total_pairs = total_pairs + 1
            // Tight AABB narrowphase + impulse response
            let bj = bodies[j]
            if body_tight_aabb(bi).overlaps(body_tight_aabb(bj)) {
              let delta = bj.pos.sub(bi.pos)
              let dist2 = delta.dot(delta)
              if dist2 > 1.0e-8 {
                let dist = dist2.sqrt()
                let n = delta.scale(1.0 / dist)
                let rel_v = bj.vel.sub(bi.vel).dot(n)
                if rel_v < 0.0 {
                  let inv_m = 1.0 / bi.mass + 1.0 / bj.mass
                  let j_imp = -(1.0 + 0.85) * rel_v / inv_m
                  let imp = n.scale(j_imp)
                  bi.vel = bi.vel.sub(imp.scale(1.0 / bi.mass))
                  bj.vel = bj.vel.add(imp.scale(1.0 / bj.mass))
                }
              }
            }
          }
        }
        true
      })
    }

    // 4. Sweeping broadphase raycasts
    for r = 0; r < 16; r = r + 1 {
      let angle = (step * 16 + r).to_double() * 0.13
      let ca = @math.cos(angle)
      let sa = @math.sin(angle)
      let orig = Vec3::new(
        ca * 22.0,
        ((r - 8).to_double()) * 2.2,
        sa * 22.0,
      )
      let dir = Vec3::new(-ca, 0.05 * (r % 3 - 1).to_double(), -sa)
      let mut best_t = 60.0
      let hits = tree.raycast(orig, dir, best_t, fn(_body_id, t) {
        if t < best_t {
          best_t = t
        }
        best_t
      })
      total_ray_hits = total_ray_hits + hits
    }
  }

  let (tree_height, total_sa, node_count) = tree.area_ratio_and_height()
  let mut energy_sum = 0.0
  let mut pos_sum = 0.0
  for i = 0; i < bodies.length(); i = i + 1 {
    let b = bodies[i]
    energy_sum = energy_sum + 0.5 * b.mass * b.vel.dot(b.vel)
    pos_sum = pos_sum + b.pos.x + b.pos.y * 1.1 + b.pos.z * 1.3
  }
  {
    scenario_id,
    tree_height,
    node_count,
    rotations: tree.rotation_count,
    reinsertions: tree.reinsert_count,
    overlap_pairs: total_pairs,
    ray_hits: total_ray_hits,
    total_surface_area: total_sa,
    energy_sum,
    pos_sum,
  }
}
