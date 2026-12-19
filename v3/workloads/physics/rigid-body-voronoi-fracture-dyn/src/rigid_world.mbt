// ============================================================================
// Rigid-Body Dynamics Engine, GC Dynamic Island Splitter & Fracture Pipeline
// ============================================================================

pub struct RigidBody {
  id : Int
  poly : ConvexPoly
  mut pos : Vec3
  mut vel : Vec3
  mut rot : Quat
  mut omega : Vec3
  mass : Double
  inv_mass : Double
  inv_inertia_local : Mat3
  mut inv_inertia_world : Mat3
  density : Double
  restitution : Double
  friction : Double
  fracture_threshold : Double
  mut accumulated_impulse : Double
  mut max_impact_impulse : Double
  mut last_impact_point : Vec3
  mut last_impact_normal : Vec3
  generation : Int
  mut alive : Bool
  is_static : Bool
}

pub struct ContactPoint {
  body_a : Int
  body_b : Int // -1 for ground plane y = 0
  world_pt : Vec3
  normal : Vec3 // from B to A
  depth : Double
  mut normal_impulse : Double
}

pub fn RigidBody::new_dynamic(
  id : Int,
  poly : ConvexPoly,
  pos : Vec3,
  vel : Vec3,
  omega : Vec3,
  density : Double,
  restitution : Double,
  friction : Double,
  fracture_threshold : Double,
  generation : Int,
) -> RigidBody {
  let mp = match poly.compute_mass_properties(density) {
    Some(m) => m
    None =>
      {
        volume: 0.01,
        centroid: Vec3::zero(),
        inertia_local: Mat3::identity(),
      }
  }
  let centered_poly = poly.recenter(mp.centroid)
  let mass = mp.volume * density
  let inv_mass = if mass > 1.0e-9 { 1.0 / mass } else { 0.0 }
  let inv_i_local = mp.inertia_local.inverse_sym()
  let rot = Quat::identity()
  let r_mat = rot.to_mat3()
  let inv_i_world = r_mat.mul(inv_i_local).mul(r_mat.transpose())
  {
    id,
    poly: centered_poly,
    pos: pos.add(mp.centroid),
    vel,
    rot,
    omega,
    mass,
    inv_mass,
    inv_inertia_local: inv_i_local,
    inv_inertia_world: inv_i_world,
    density,
    restitution,
    friction,
    fracture_threshold,
    accumulated_impulse: 0.0,
    max_impact_impulse: 0.0,
    last_impact_point: pos,
    last_impact_normal: Vec3::new(0.0, 1.0, 0.0),
    generation,
    alive: true,
    is_static: false,
  }
}

pub fn RigidBody::new_static_box(
  id : Int,
  hx : Double,
  hy : Double,
  hz : Double,
  pos : Vec3,
  restitution : Double,
  friction : Double,
) -> RigidBody {
  {
    id,
    poly: ConvexPoly::from_box(hx, hy, hz),
    pos,
    vel: Vec3::zero(),
    rot: Quat::identity(),
    omega: Vec3::zero(),
    mass: 0.0,
    inv_mass: 0.0,
    inv_inertia_local: Mat3::zero(),
    inv_inertia_world: Mat3::zero(),
    density: 0.0,
    restitution,
    friction,
    fracture_threshold: 1.0e30,
    accumulated_impulse: 0.0,
    max_impact_impulse: 0.0,
    last_impact_point: pos,
    last_impact_normal: Vec3::new(0.0, 1.0, 0.0),
    generation: 0,
    alive: true,
    is_static: true,
  }
}

pub fn RigidBody::update_inertia_world(self : RigidBody) -> Unit {
  if self.is_static {
    return
  }
  let r = self.rot.to_mat3()
  self.inv_inertia_world = r.mul(self.inv_inertia_local).mul(r.transpose())
}

pub fn RigidBody::world_aabb(self : RigidBody) -> Aabb {
  let r = self.rot.to_mat3()
  let mut bmin = Vec3::new(1.0e30, 1.0e30, 1.0e30)
  let mut bmax = Vec3::new(-1.0e30, -1.0e30, -1.0e30)
  for i = 0; i < self.poly.vertices.length(); i = i + 1 {
    let wp = self.pos.add(r.mul_vec(self.poly.vertices[i]))
    bmin = bmin.min_comp(wp)
    bmax = bmax.max_comp(wp)
  }
  { min: bmin, max: bmax }
}

pub fn RigidBody::support_world(self : RigidBody, dir_world : Vec3) -> Vec3 {
  let r = self.rot.to_mat3()
  let dir_local = r.transpose().mul_vec(dir_world)
  let mut best_dot = -1.0e30
  let mut best_v = self.poly.vertices[0]
  for i = 0; i < self.poly.vertices.length(); i = i + 1 {
    let d = self.poly.vertices[i].dot(dir_local)
    if d > best_dot {
      best_dot = d
      best_v = self.poly.vertices[i]
    }
  }
  self.pos.add(r.mul_vec(best_v))
}

pub struct RigidWorld {
  bodies : Array[RigidBody]
  gravity : Vec3
  rng : SplitMix64
  mut next_id : Int
  mut shatter_events : Int
  mut total_shards_spawned : Int
  mut total_mass_err : Double
  mut total_momentum_err : Double
  mut total_islands_built : Int
  fracture_policy : (RigidBody, Double) -> Int
}

pub fn RigidWorld::new(
  seed : UInt64,
  gravity : Vec3,
  fracture_policy : (RigidBody, Double) -> Int,
) -> RigidWorld {
  {
    bodies: [],
    gravity,
    rng: SplitMix64::new(seed),
    next_id: 0,
    shatter_events: 0,
    total_shards_spawned: 0,
    total_mass_err: 0.0,
    total_momentum_err: 0.0,
    total_islands_built: 0,
    fracture_policy,
  }
}

pub fn RigidWorld::add_body(self : RigidWorld, body : RigidBody) -> Int {
  let idx = self.bodies.length()
  self.bodies.push(body)
  if body.id >= self.next_id {
    self.next_id = body.id + 1
  }
  idx
}

/// Detects ground contacts (y <= 0) and convex polyhedron pair contacts via
/// face-normal SAT separation + deepest support vertex clipping.
fn detect_contacts(world : RigidWorld) -> Array[ContactPoint] {
  let contacts : Array[ContactPoint] = []
  let n = world.bodies.length()
  let aabbs : Array[Aabb] = Array::make(n, {
    min: Vec3::zero(),
    max: Vec3::zero(),
  })

  for i = 0; i < n; i = i + 1 {
    let b = world.bodies[i]
    if !b.alive {
      continue
    }
    aabbs[i] = b.world_aabb()
    if !b.is_static {
      let r = b.rot.to_mat3()
      // Collect up to 4 deepest ground-penetrating vertices for stable resting contact
      for vi = 0; vi < b.poly.vertices.length(); vi = vi + 1 {
        let wp = b.pos.add(r.mul_vec(b.poly.vertices[vi]))
        if wp.y < 0.0 {
          contacts.push({
            body_a: i,
            body_b: -1,
            world_pt: Vec3::new(wp.x, 0.0, wp.z),
            normal: Vec3::new(0.0, 1.0, 0.0),
            depth: -wp.y,
            normal_impulse: 0.0,
          })
        }
      }
    }
  }

  for i = 0; i < n; i = i + 1 {
    let ba = world.bodies[i]
    if !ba.alive {
      continue
    }
    for j = i + 1; j < n; j = j + 1 {
      let bb = world.bodies[j]
      if !bb.alive || (ba.is_static && bb.is_static) {
        continue
      }
      if !aabbs[i].overlaps(aabbs[j]) {
        continue
      }
      // Bounding sphere quick check
      let diff = ba.pos.sub(bb.pos)
      let r_sum = ba.poly.radius + bb.poly.radius
      if diff.norm_sq() > r_sum * r_sum {
        continue
      }

      // SAT over face normals of A and B to find minimum penetration axis
      let ra = ba.rot.to_mat3()
      let rb = bb.rot.to_mat3()
      let mut min_pen = 1.0e30
      let mut best_n = Vec3::new(0.0, 1.0, 0.0)
      let mut best_pt = ba.pos.add(bb.pos).scale(0.5)
      let mut separated = false

      // Test A's face normals (pointing from A to B; flip to B->A at end)
      for fi = 0; fi < ba.poly.faces.length(); fi = fi + 1 {
        let n_w = ra.mul_vec(ba.poly.faces[fi].normal).normalized()
        let f_pt_a = ba.pos.add(ra.mul_vec(ba.poly.vertices[ba.poly.faces[fi].indices[0]]))
        let sup_b = bb.support_world(n_w.scale(-1.0))
        let pen = f_pt_a.sub(sup_b).dot(n_w)
        if pen <= 0.0 {
          separated = true
          break
        }
        if pen < min_pen {
          min_pen = pen
          best_n = n_w.scale(-1.0) // B -> A
          best_pt = sup_b.add(n_w.scale(0.5 * pen))
        }
      }
      if separated {
        continue
      }

      // Test B's face normals
      for fi = 0; fi < bb.poly.faces.length(); fi = fi + 1 {
        let n_w = rb.mul_vec(bb.poly.faces[fi].normal).normalized()
        let f_pt_b = bb.pos.add(rb.mul_vec(bb.poly.vertices[bb.poly.faces[fi].indices[0]]))
        let sup_a = ba.support_world(n_w.scale(-1.0))
        let pen = f_pt_b.sub(sup_a).dot(n_w)
        if pen <= 0.0 {
          separated = true
          break
        }
        if pen < min_pen {
          min_pen = pen
          best_n = n_w // B -> A
          best_pt = sup_a.add(n_w.scale(0.5 * pen))
        }
      }
      if separated || min_pen > 1.0e20 {
        continue
      }

      // Ensure normal points from B to A
      if best_n.dot(ba.pos.sub(bb.pos)) < 0.0 {
        best_n = best_n.scale(-1.0)
      }

      contacts.push({
        body_a: i,
        body_b: j,
        world_pt: best_pt,
        normal: best_n,
        depth: min_pen,
        normal_impulse: 0.0,
      })
    }
  }
  contacts
}

/// GC Dynamic Island Splitter: builds contact adjacency graph across live
/// dynamic rigid bodies and partitions them into connected islands using Deque BFS.
fn build_contact_islands(
  bodies : Array[RigidBody],
  contacts : Array[ContactPoint],
) -> Array[Array[Int]] {
  let n_b = bodies.length()
  let adj : Array[Array[Int]] = Array::makei(n_b, fn(_i) { [] })
  let contact_links : Array[Array[Int]] = Array::makei(n_b, fn(_i) { [] })

  for ci = 0; ci < contacts.length(); ci = ci + 1 {
    let c = contacts[ci]
    let a = c.body_a
    let b = c.body_b
    if a >= 0 && !bodies[a].is_static {
      contact_links[a].push(ci)
    }
    if b >= 0 && !bodies[b].is_static {
      contact_links[b].push(ci)
    }
    if a >= 0 && b >= 0 && !bodies[a].is_static && !bodies[b].is_static {
      adj[a].push(b)
      adj[b].push(a)
    }
  }

  let visited_b : Array[Bool] = Array::make(n_b, false)
  let visited_c : Array[Bool] = Array::make(contacts.length(), false)
  let islands : Array[Array[Int]] = []
  let queue : @deque.Deque[Int] = @deque.from_array([])

  for i = 0; i < n_b; i = i + 1 {
    let bi = bodies[i]
    if !bi.alive || bi.is_static || visited_b[i] {
      continue
    }
    if contact_links[i].length() == 0 {
      continue
    }
    let island_contacts : Array[Int] = []
    visited_b[i] = true
    queue.push_back(i)

    while true {
      let u = match queue.pop_front() {
        Some(v) => v
        None => break
      }
      let cl = contact_links[u]
      for k = 0; k < cl.length(); k = k + 1 {
        let cid = cl[k]
        if !visited_c[cid] {
          visited_c[cid] = true
          island_contacts.push(cid)
        }
      }
      let nbs = adj[u]
      for k = 0; k < nbs.length(); k = k + 1 {
        let v = nbs[k]
        if !visited_b[v] {
          visited_b[v] = true
          queue.push_back(v)
        }
      }
    }
    if island_contacts.length() > 0 {
      islands.push(island_contacts)
    }
  }
  islands
}

/// Solves a single contact island via Sequential Impulse PGS iterations.
fn solve_island_contacts(
  world : RigidWorld,
  contacts : Array[ContactPoint],
  island_cids : Array[Int],
  dt : Double,
  iterations : Int,
) -> Unit {
  let baumgarte = 0.22
  let slop = 0.002

  for iter = 0; iter < iterations; iter = iter + 1 {
    for k = 0; k < island_cids.length(); k = k + 1 {
      let c = contacts[island_cids[k]]
      let a = world.bodies[c.body_a]
      let has_b = c.body_b >= 0
      let ra = c.world_pt.sub(a.pos)
      let mut va = a.vel.add(a.omega.cross(ra))

      let mut vb = Vec3::zero()
      let mut rb = Vec3::zero()
      let mut inv_mb = 0.0
      let mut inv_ib = Mat3::zero()
      let mut rest_b = a.restitution
      let mut fric_b = a.friction

      if has_b {
        let b = world.bodies[c.body_b]
        rb = c.world_pt.sub(b.pos)
        vb = b.vel.add(b.omega.cross(rb))
        inv_mb = b.inv_mass
        inv_ib = b.inv_inertia_world
        rest_b = b.restitution
        fric_b = b.friction
      }

      let rel_v = va.sub(vb)
      let vn = rel_v.dot(c.normal)
      let e = if vn < -0.6 { min_d(a.restitution, rest_b) } else { 0.0 }
      let bias = -baumgarte / dt * max_d(0.0, c.depth - slop)

      let ra_x_n = ra.cross(c.normal)
      let rb_x_n = rb.cross(c.normal)
      let ang_a = a.inv_inertia_world.mul_vec(ra_x_n).cross(ra).dot(c.normal)
      let ang_b = if has_b {
        inv_ib.mul_vec(rb_x_n).cross(rb).dot(c.normal)
      } else {
        0.0
      }
      let k_n = a.inv_mass + inv_mb + ang_a + ang_b
      if k_n <= 1.0e-12 {
        continue
      }

      let dj = -(vn * (1.0 + e) + bias) / k_n
      let old_j = c.normal_impulse
      let new_j = max_d(0.0, old_j + dj)
      let imp_n = new_j - old_j
      c.normal_impulse = new_j

      let impulse_vec = c.normal.scale(imp_n)
      if !a.is_static {
        a.vel = a.vel.add(impulse_vec.scale(a.inv_mass))
        a.omega = a.omega.add(a.inv_inertia_world.mul_vec(ra.cross(impulse_vec)))
      }
      if has_b {
        let b = world.bodies[c.body_b]
        if !b.is_static {
          b.vel = b.vel.sub(impulse_vec.scale(b.inv_mass))
          b.omega = b.omega.sub(b.inv_inertia_world.mul_vec(rb.cross(impulse_vec)))
        }
      }

      // Coulomb friction impulse
      va = a.vel.add(a.omega.cross(ra))
      if has_b {
        let b = world.bodies[c.body_b]
        vb = b.vel.add(b.omega.cross(rb))
      }
      let rv2 = va.sub(vb)
      let tang = rv2.sub(c.normal.scale(rv2.dot(c.normal)))
      let t_len = tang.norm()
      if t_len > 1.0e-9 && imp_n > 0.0 {
        let t_dir = tang.scale(1.0 / t_len)
        let ra_x_t = ra.cross(t_dir)
        let rb_x_t = rb.cross(t_dir)
        let kt = a.inv_mass +
          inv_mb +
          a.inv_inertia_world.mul_vec(ra_x_t).cross(ra).dot(t_dir) +
          (if has_b { inv_ib.mul_vec(rb_x_t).cross(rb).dot(t_dir) } else { 0.0 })
        if kt > 1.0e-12 {
          let mu = 0.5 * (a.friction + fric_b)
          let jt = clamp_d(-rv2.dot(t_dir) / kt, -mu * imp_n, mu * imp_n)
          let imp_t = t_dir.scale(jt)
          if !a.is_static {
            a.vel = a.vel.add(imp_t.scale(a.inv_mass))
            a.omega = a.omega.add(a.inv_inertia_world.mul_vec(ra.cross(imp_t)))
          }
          if has_b {
            let b = world.bodies[c.body_b]
            if !b.is_static {
              b.vel = b.vel.sub(imp_t.scale(b.inv_mass))
              b.omega = b.omega.sub(b.inv_inertia_world.mul_vec(rb.cross(imp_t)))
            }
          }
        }
      }
    }
  }

  // Accumulate solved impact impulse for fracture evaluation
  for k = 0; k < island_cids.length(); k = k + 1 {
    let c = contacts[island_cids[k]]
    if c.normal_impulse <= 0.0 {
      continue
    }
    let a = world.bodies[c.body_a]
    if !a.is_static {
      a.accumulated_impulse = a.accumulated_impulse + c.normal_impulse
      if c.normal_impulse > a.max_impact_impulse {
        a.max_impact_impulse = c.normal_impulse
        a.last_impact_point = c.world_pt
        a.last_impact_normal = c.normal
      }
    }
    if c.body_b >= 0 {
      let b = world.bodies[c.body_b]
      if !b.is_static {
        b.accumulated_impulse = b.accumulated_impulse + c.normal_impulse
        if c.normal_impulse > b.max_impact_impulse {
          b.max_impact_impulse = c.normal_impulse
          b.last_impact_point = c.world_pt
          b.last_impact_normal = c.normal.scale(-1.0)
        }
      }
    }
  }
}

/// Triggers runtime Voronoi shatter on over-stressed bodies, spawning
/// inertia-conserving rigid debris shards.
fn process_fractures(world : RigidWorld) -> Unit {
  let current_len = world.bodies.length()
  for i = 0; i < current_len; i = i + 1 {
    let b = world.bodies[i]
    if !b.alive || b.is_static {
      continue
    }
    let target_shards = (world.fracture_policy)(b, b.max_impact_impulse)
    if target_shards < 2 {
      // Decay transient impact spike while retaining partial fatigue stress
      b.max_impact_impulse = b.max_impact_impulse * 0.85
      continue
    }

    let r_mat = b.rot.to_mat3()
    let r_inv = r_mat.transpose()
    let local_impact = r_inv.mul_vec(b.last_impact_point.sub(b.pos))
    let local_normal = r_inv.mul_vec(b.last_impact_normal).normalized()

    let seeds = generate_impact_seeds(
      b.poly,
      local_impact,
      local_normal,
      target_shards,
      world.rng,
    )
    let shards = shatter_poly_voronoi(
      b.poly,
      seeds,
      b.density,
      b.generation == 0,
    )
    if shards.length() < 2 {
      continue
    }

    // Record parent linear & angular momentum before splitting
    let p_parent = b.vel.scale(b.mass)
    let i_world_parent = r_mat.mul(b.inv_inertia_local.inverse_sym()).mul(r_inv)
    let l_parent = i_world_parent.mul_vec(b.omega)

    b.alive = false
    world.shatter_events = world.shatter_events + 1

    let mut shard_mass_sum = 0.0
    for k = 0; k < shards.length(); k = k + 1 {
      shard_mass_sum = shard_mass_sum + shards[k].mass
    }

    // Conservation scale factor (accounts for tiny sliver-cell discards if any)
    let mass_ratio = if shard_mass_sum > 1.0e-9 {
      b.mass / shard_mass_sum
    } else {
      1.0
    }
    world.total_mass_err = world.total_mass_err + abs_d(b.mass - shard_mass_sum)

    // Spawn shards with rigid-body kinematics v_i = v_cm + omega x r_i
    let spawned : Array[RigidBody] = []
    for k = 0; k < shards.length(); k = k + 1 {
      let sh = shards[k]
      let world_offset = r_mat.mul_vec(sh.local_centroid)
      let world_pos = b.pos.add(world_offset)
      let shard_vel = b.vel.add(b.omega.cross(world_offset))
      // Small zero-sum outward crack-opening separation speed scaled by generation
      let nb = RigidBody::new_dynamic(
        world.next_id,
        sh.poly,
        world_pos.sub(sh.local_centroid),
        shard_vel,
        b.omega,
        b.density * mass_ratio,
        b.restitution,
        b.friction,
        b.fracture_threshold * 1.35,
        b.generation + 1,
      )
      nb.pos = world_pos
      nb.rot = b.rot
      nb.update_inertia_world()
      spawned.push(nb)
      world.next_id = world.next_id + 1
    }

    // Verify linear and angular momentum conservation across spawned debris
    let mut p_shards = Vec3::zero()
    let mut l_shards = Vec3::zero()
    for k = 0; k < spawned.length(); k = k + 1 {
      let sb = spawned[k]
      p_shards = p_shards.add(sb.vel.scale(sb.mass))
      let sr = sb.rot.to_mat3()
      let si_w = sr.mul(sb.inv_inertia_local.inverse_sym()).mul(sr.transpose())
      let r_off = sb.pos.sub(b.pos)
      l_shards = l_shards.add(si_w.mul_vec(sb.omega)).add(r_off.cross(sb.vel.scale(sb.mass)))
      ignore(world.add_body(sb))
      world.total_shards_spawned = world.total_shards_spawned + 1
    }
    world.total_momentum_err = world.total_momentum_err +
      p_parent.sub(p_shards).norm() +
      l_parent.sub(l_shards).norm() * 0.1
  }
}

pub fn RigidWorld::step(self : RigidWorld, dt : Double, solver_iters : Int) -> Unit {
  // 1. Apply gravity and symplectic velocity integration
  for i = 0; i < self.bodies.length(); i = i + 1 {
    let b = self.bodies[i]
    if !b.alive || b.is_static {
      continue
    }
    b.vel = b.vel.add(self.gravity.scale(dt))
    // Mild angular damping for numerical stability
    b.omega = b.omega.scale(0.998)
  }

  // 2. Contact detection & GC dynamic island splitting
  let contacts = detect_contacts(self)
  let islands = build_contact_islands(self.bodies, contacts)
  self.total_islands_built = self.total_islands_built + islands.length()

  for isl = 0; isl < islands.length(); isl = isl + 1 {
    solve_island_contacts(self, contacts, islands[isl], dt, solver_iters)
  }

  // 3. Position & orientation integration
  for i = 0; i < self.bodies.length(); i = i + 1 {
    let b = self.bodies[i]
    if !b.alive || b.is_static {
      continue
    }
    b.pos = b.pos.add(b.vel.scale(dt))
    b.rot = b.rot.integrate(b.omega, dt)
    b.update_inertia_world()
  }

  // 4. Runtime Voronoi fracture check
  process_fractures(self)
}
