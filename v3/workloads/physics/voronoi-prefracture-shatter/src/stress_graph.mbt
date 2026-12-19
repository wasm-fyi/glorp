// ============================================================================
// GC Convex Shard Connectivity Graph, Stress Propagation & Wasm Exception Recovery
// ============================================================================

pub suberror ShatterError {
  DegenerateShard(Int)
  InvalidBondTopology(Int, Int)
  MissingAnchorSupport(Int)
}

pub struct ShardNode {
  id : Int
  cell : ConvexCell
  centroid : Vec3
  volume : Double
  mass : Double
  anchored : Bool
  adj_bonds : Array[Int]
  mut pos : Vec3
  mut vel : Vec3
  mut impulse_accum : Double
  mut cluster_id : Int
}

pub struct JointBond {
  id : Int
  shard_a : Int
  shard_b : Int
  facet_center : Vec3
  facet_normal : Vec3
  facet_area : Double
  cohesive_strength : Double
  mut peak_stress : Double
  mut broken : Bool
}

pub struct PrefractureGraph {
  shards : Array[ShardNode]
  bonds : Array[JointBond]
  mut broken_count : Int
  mut exceptions_handled : Int
  mut detached_clusters : Int
  mut falling_mass : Double
  mut anchored_mass : Double
}

priv struct DistSeed {
  idx : Int
  dist_sq : Double
}

impl Eq for DistSeed with equal(self, other) {
  self.idx == other.idx && self.dist_sq == other.dist_sq
}

impl Compare for DistSeed with compare(self, other) {
  if self.dist_sq != other.dist_sq {
    other.dist_sq.compare(self.dist_sq)
  } else {
    other.idx.compare(self.idx)
  }
}

priv struct StressWaveItem {
  shard_idx : Int
  wave_energy : Double
}

impl Eq for StressWaveItem with equal(self, other) {
  self.shard_idx == other.shard_idx && self.wave_energy == other.wave_energy
}

impl Compare for StressWaveItem with compare(self, other) {
  if self.wave_energy != other.wave_energy {
    self.wave_energy.compare(other.wave_energy)
  } else {
    other.shard_idx.compare(self.shard_idx)
  }
}

/// Boolean-carves a convex domain by a sequence of clipping planes or exclusion
/// cavities, then tessellates each surviving Voronoi seed into convex shards
/// and extracts the undirected GC shard-connectivity bond graph.
pub fn build_prefracture_graph(
  domain_boxes : Array[ConvexCell],
  seeds : Array[Vec3],
  density : Double,
  tensile_strength : Double,
  anchor_fn : (Vec3) -> Bool,
) -> PrefractureGraph {
  let shards : Array[ShardNode] = []
  let seed_to_shard : @hashmap.HashMap[Int, Int] = @hashmap.from_array([])
  let mut exceptions_handled = 0

  // Helper that raises ShatterError if a Voronoi cell collapses during boolean clipping
  let clip_seed_cell = fn(seed_idx : Int) -> (ConvexCell, Double, Vec3) raise ShatterError {
    let si = seeds[seed_idx]
    let pq : @priority_queue.PriorityQueue[DistSeed] = @priority_queue.from_array([])
    for j = 0; j < seeds.length(); j = j + 1 {
      if j == seed_idx {
        continue
      }
      let d2 = seeds[j].sub(si).norm_sq()
      if d2 > 1.0e-12 {
        pq.push({ idx: j, dist_sq: d2 })
      }
    }
    // Start with the domain cell containing `si` (or first domain cell)
    let mut cell = domain_boxes[seed_idx % domain_boxes.length()]
    while true {
      let nb = match pq.pop() {
        Some(v) => v
        None => break
      }
      let sj = seeds[nb.idx]
      let diff = sj.sub(si)
      let dist = diff.norm()
      if dist <= 1.0e-9 {
        continue
      }
      let mid = si.add(sj).scale(0.5)
      let nrm = diff.scale(1.0 / dist)
      match cell.clip_halfspace_tagged(mid, nrm, nb.idx) {
        Some(c) => cell = c
        None => raise DegenerateShard(seed_idx)
      }
    }
    let (vol, ctr) = cell.volume_and_centroid()
    if vol <= 1.0e-6 {
      raise DegenerateShard(seed_idx)
    }
    (cell, vol, ctr)
  }

  for i = 0; i < seeds.length(); i = i + 1 {
    try {
      let (cell, vol, ctr) = clip_seed_cell(i)
      let sid = shards.length()
      seed_to_shard.set(i, sid)
      shards.push({
        id: sid,
        cell,
        centroid: ctr,
        volume: vol,
        mass: vol * density,
        anchored: anchor_fn(ctr),
        adj_bonds: [],
        pos: Vec3::zero(),
        vel: Vec3::zero(),
        impulse_accum: 0.0,
        cluster_id: -1,
      })
    } catch {
      DegenerateShard(_) => exceptions_handled = exceptions_handled + 1
      _ => exceptions_handled = exceptions_handled + 1
    }
  }

  // Extract unique shared Voronoi facet bonds across adjacent shards
  let bonds : Array[JointBond] = []
  let bond_seen : @hashmap.HashMap[Int64, Int] = @hashmap.from_array([])

  let add_bond = fn(sa : Int, sb : Int, fc : Vec3, fnrm : Vec3, area : Double) -> Unit raise ShatterError {
    if sa == sb || area <= 1.0e-7 {
      raise InvalidBondTopology(sa, sb)
    }
    let lo = if sa < sb { sa } else { sb }
    let hi = if sa < sb { sb } else { sa }
    let key = (lo.to_int64() << 32) | (hi.to_int64() & 0xffffffffL)
    match bond_seen.get(key) {
      Some(_) => ()
      None => {
        let bid = bonds.length()
        bond_seen.set(key, bid)
        bonds.push({
          id: bid,
          shard_a: sa,
          shard_b: sb,
          facet_center: fc,
          facet_normal: fnrm,
          facet_area: area,
          cohesive_strength: tensile_strength * area,
          peak_stress: 0.0,
          broken: false,
        })
        shards[sa].adj_bonds.push(bid)
        shards[sb].adj_bonds.push(bid)
      }
    }
  }

  for sa = 0; sa < shards.length(); sa = sa + 1 {
    let cell = shards[sa].cell
    for fi = 0; fi < cell.faces.length(); fi = fi + 1 {
      let tag = cell.faces[fi].neighbor_tag
      if tag < 0 {
        continue
      }
      match seed_to_shard.get(tag) {
        Some(sb) => {
          let (area, fctr) = cell.face_area_and_center(fi)
          try {
            add_bond(sa, sb, fctr, cell.faces[fi].normal, area)
          } catch {
            InvalidBondTopology(_, _) => exceptions_handled = exceptions_handled + 1
            _ => exceptions_handled = exceptions_handled + 1
          }
        }
        None => ()
      }
    }
  }

  {
    shards,
    bonds,
    broken_count: 0,
    exceptions_handled,
    detached_clusters: 0,
    falling_mass: 0.0,
    anchored_mass: 0.0,
  }
}

/// Propagates an impact stress wavefront from `impact_pt` with `impulse_vec`
/// through the shard connectivity graph, breaking joints whose stress exceeds
/// the typed failure criterion `bond_fails`.
pub fn PrefractureGraph::apply_impact_and_shatter(
  self : PrefractureGraph,
  impact_pt : Vec3,
  impulse_vec : Vec3,
  attenuation : Double,
  bond_fails : (JointBond, Double, Double) -> Bool,
) -> Unit {
  if self.shards.length() == 0 {
    return
  }

  let imp_mag = impulse_vec.norm()
  let imp_dir = impulse_vec.normalized()
  let pq : @priority_queue.PriorityQueue[StressWaveItem] = @priority_queue.from_array([])

  // Seed wavefront at shards nearest to impact point
  for i = 0; i < self.shards.length(); i = i + 1 {
    let d = self.shards[i].centroid.sub(impact_pt).norm()
    let direct = imp_mag / (1.0 + 3.2 * d * d)
    if direct > 0.05 * imp_mag {
      self.shards[i].impulse_accum = self.shards[i].impulse_accum + direct
      pq.push({ shard_idx: i, wave_energy: direct })
    }
  }

  let visited : Array[Bool] = Array::make(self.shards.length(), false)
  while true {
    let item = match pq.pop() {
      Some(v) => v
      None => break
    }
    let u = item.shard_idx
    if visited[u] || item.wave_energy < 1.0 {
      continue
    }
    visited[u] = true

    let su = self.shards[u]
    let adj = su.adj_bonds
    for k = 0; k < adj.length(); k = k + 1 {
      let bid = adj[k]
      let bond = self.bonds[bid]
      if bond.broken {
        continue
      }
      let v = if bond.shard_a == u { bond.shard_b } else { bond.shard_a }
      let sv = self.shards[v]

      // Compute directional tensile/shear stress across joint facet
      let align = abs_d(bond.facet_normal.dot(imp_dir))
      let shear = (1.0 - align * align).sqrt()
      let span = sv.centroid.sub(su.centroid).norm()
      let stress_load = item.wave_energy * (0.65 * align + 0.55 * shear) / (1.0 + 0.4 * span)
      if stress_load > bond.peak_stress {
        bond.peak_stress = stress_load
      }

      if bond_fails(bond, stress_load, su.mass + sv.mass) {
        bond.broken = true
        self.broken_count = self.broken_count + 1
        // Broken bond reflects & dissipates part of wavefront
        let residual = item.wave_energy * attenuation * 0.45
        if !visited[v] && residual > 1.0 {
          sv.impulse_accum = sv.impulse_accum + residual
          pq.push({ shard_idx: v, wave_energy: residual })
        }
      } else {
        let transmitted = item.wave_energy * attenuation
        if !visited[v] && transmitted > 1.0 {
          sv.impulse_accum = sv.impulse_accum + transmitted
          pq.push({ shard_idx: v, wave_energy: transmitted })
        }
      }
    }
  }
}

/// Evaluates connected components over unbroken JointBonds via Deque BFS.
/// Components without any anchored shard detach as rigid debris and simulate
/// post-fracture ballistic separation under gravity.
pub fn PrefractureGraph::split_and_simulate_debris(
  self : PrefractureGraph,
  impact_pt : Vec3,
  impulse_vec : Vec3,
  steps : Int,
  dt : Double,
) -> Double {
  let n = self.shards.length()
  let visited : Array[Bool] = Array::make(n, false)
  let queue : @deque.Deque[Int] = @deque.from_array([])

  let mut cluster_idx = 0
  let mut detached_cnt = 0
  let mut fall_mass = 0.0
  let mut anch_mass = 0.0

  let check_anchor = fn(members : Array[Int]) -> Bool raise ShatterError {
    for k = 0; k < members.length(); k = k + 1 {
      if self.shards[members[k]].anchored {
        return true
      }
    }
    raise MissingAnchorSupport(cluster_idx)
  }

  for i = 0; i < n; i = i + 1 {
    if visited[i] {
      continue
    }
    let members : Array[Int] = []
    visited[i] = true
    queue.push_back(i)

    while true {
      let u = match queue.pop_front() {
        Some(v) => v
        None => break
      }
      members.push(u)
      self.shards[u].cluster_id = cluster_idx
      let adj = self.shards[u].adj_bonds
      for k = 0; k < adj.length(); k = k + 1 {
        let bond = self.bonds[adj[k]]
        if bond.broken {
          continue
        }
        let nb = if bond.shard_a == u { bond.shard_b } else { bond.shard_a }
        if !visited[nb] {
          visited[nb] = true
          queue.push_back(nb)
        }
      }
    }

    let is_anchored = try {
      check_anchor(members)
    } catch {
      MissingAnchorSupport(_) => {
        self.exceptions_handled = self.exceptions_handled + 1
        false
      }
      _ => false
    }

    let mut comp_mass = 0.0
    let mut comp_imp = 0.0
    let mut comp_ctr = Vec3::zero()
    for k = 0; k < members.length(); k = k + 1 {
      let sh = self.shards[members[k]]
      comp_mass = comp_mass + sh.mass
      comp_imp = comp_imp + sh.impulse_accum
      comp_ctr = comp_ctr.add(sh.centroid.scale(sh.mass))
    }

    if is_anchored {
      anch_mass = anch_mass + comp_mass
    } else {
      detached_cnt = detached_cnt + 1
      fall_mass = fall_mass + comp_mass
      let avg_ctr = if comp_mass > 1.0e-9 {
        comp_ctr.scale(1.0 / comp_mass)
      } else {
        impact_pt
      }
      let out_dir = avg_ctr.sub(impact_pt).normalized()
      let cluster_vel = impulse_vec.scale(0.08 / max_d(comp_mass, 1.0)).add(
        out_dir.scale(min_d(comp_imp * 0.008 / max_d(comp_mass, 1.0), 14.0)),
      )
      for k = 0; k < members.length(); k = k + 1 {
        self.shards[members[k]].vel = cluster_vel
      }
    }
    cluster_idx = cluster_idx + 1
  }

  self.detached_clusters = detached_cnt
  self.falling_mass = fall_mass
  self.anchored_mass = anch_mass

  // Ballistic + floor bounce simulation for detached debris shards
  let grav = Vec3::new(0.0, -9.81, 0.0)
  for _s = 0; _s < steps; _s = _s + 1 {
    for i = 0; i < n; i = i + 1 {
      let sh = self.shards[i]
      if sh.anchored || sh.vel.norm_sq() == 0.0 {
        continue
      }
      sh.vel = sh.vel.add(grav.scale(dt))
      sh.pos = sh.pos.add(sh.vel.scale(dt))
      let world_y = sh.centroid.y + sh.pos.y
      if world_y < 0.08 {
        sh.pos = Vec3::new(sh.pos.x, 0.08 - sh.centroid.y, sh.pos.z)
        if sh.vel.y < 0.0 {
          sh.vel = Vec3::new(sh.vel.x * 0.72, -sh.vel.y * 0.28, sh.vel.z * 0.72)
        }
      }
    }
  }

  let mut ke = 0.0
  for i = 0; i < n; i = i + 1 {
    let sh = self.shards[i]
    ke = ke + 0.5 * sh.mass * sh.vel.norm_sq()
  }
  ke
}
