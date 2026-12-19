// ============================================================================
// Dynamic Runtime 3D Voronoi Shatter Engine with Inertia Conservation
// ============================================================================

pub struct VoronoiShard {
  poly : ConvexPoly
  local_centroid : Vec3
  mass : Double
  inertia_local : Mat3
}

priv struct NeighborSeed {
  idx : Int
  dist_sq : Double
}

impl Eq for NeighborSeed with equal(self, other) {
  self.idx == other.idx && self.dist_sq == other.dist_sq
}

/// Min-heap order for PriorityQueue (MoonBit PriorityQueue pops largest first,
/// so reverse comparison to pop closest seed first).
impl Compare for NeighborSeed with compare(self, other) {
  if self.dist_sq != other.dist_sq {
    other.dist_sq.compare(self.dist_sq)
  } else {
    other.idx.compare(self.idx)
  }
}

/// Generates impact-clustered Voronoi seed points in the rigid body's local space.
pub fn generate_impact_seeds(
  poly : ConvexPoly,
  local_impact : Vec3,
  local_normal : Vec3,
  shard_count : Int,
  rng : SplitMix64,
) -> Array[Vec3] {
  // Compute local AABB
  let mut bmin = poly.vertices[0]
  let mut bmax = poly.vertices[0]
  for i = 1; i < poly.vertices.length(); i = i + 1 {
    bmin = bmin.min_comp(poly.vertices[i])
    bmax = bmax.max_comp(poly.vertices[i])
  }
  let ext = bmax.sub(bmin)
  let seeds : Array[Vec3] = []

  // First half: radial logarithmic clustering around local_impact
  let n_close = shard_count / 2
  for i = 0; i < n_close; i = i + 1 {
    let u = rng.next_range(-1.0, 1.0)
    let v = rng.next_range(-1.0, 1.0)
    let w = rng.next_range(-1.0, 1.0)
    let dir = Vec3::new(u, v, w).normalized()
    let r = (0.08 + 0.55 * rng.next_f01() * rng.next_f01()) * poly.radius
    // Flatten slightly along impact normal to produce realistic spall plates
    let aniso = dir.sub(local_normal.scale(0.35 * dir.dot(local_normal)))
    let pt = local_impact.add(aniso.scale(r))
    seeds.push({
      x: clamp_d(pt.x, bmin.x + 0.02 * ext.x, bmax.x - 0.02 * ext.x),
      y: clamp_d(pt.y, bmin.y + 0.02 * ext.y, bmax.y - 0.02 * ext.y),
      z: clamp_d(pt.z, bmin.z + 0.02 * ext.z, bmax.z - 0.02 * ext.z),
    })
  }
  // Remainder: stratified across the body's AABB
  for i = n_close; i < shard_count; i = i + 1 {
    let fx = rng.next_range(0.06, 0.94)
    let fy = rng.next_range(0.06, 0.94)
    let fz = rng.next_range(0.06, 0.94)
    seeds.push({
      x: bmin.x + fx * ext.x,
      y: bmin.y + fy * ext.y,
      z: bmin.z + fz * ext.z,
    })
  }
  seeds
}

/// Shatters `poly` at runtime against Voronoi seeds using nearest-neighbor priority
/// ordering and exact 3D half-space polyhedral clipping.
pub fn shatter_poly_voronoi(
  poly : ConvexPoly,
  seeds : Array[Vec3],
  density : Double,
  rebuild_hulls : Bool,
) -> Array[VoronoiShard] {
  let shards : Array[VoronoiShard] = []
  let n_s = seeds.length()
  if n_s < 2 {
    return shards
  }

  for i = 0; i < n_s; i = i + 1 {
    let si = seeds[i]
    let pq : @priority_queue.PriorityQueue[NeighborSeed] = @priority_queue.from_array([])
    for j = 0; j < n_s; j = j + 1 {
      if i == j {
        continue
      }
      let d2 = seeds[j].sub(si).norm_sq()
      if d2 > 1.0e-12 {
        pq.push({ idx: j, dist_sq: d2 })
      }
    }

    let mut cell = poly
    let mut alive = true
    while alive {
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
      // Early-out: if current cell bounding sphere around si cannot cross bisector
      let half_d = 0.5 * dist
      if half_d > cell.radius * 2.05 && si.norm() + cell.radius < half_d {
        break
      }
      let mid = si.add(sj).scale(0.5)
      let nrm = diff.scale(1.0 / dist)
      match cell.clip_halfspace(mid, nrm) {
        Some(clipped) => cell = clipped
        None => alive = false
      }
    }

    if !alive {
      continue
    }

    // Optionally reconstruct runtime convex hull from cell vertices to clean sliver planes
    let final_poly = if rebuild_hulls && cell.vertices.length() >= 4 {
      match ConvexPoly::from_points(cell.vertices) {
        Some(rebuilt) => rebuilt
        None => cell
      }
    } else {
      cell
    }

    match final_poly.compute_mass_properties(density) {
      Some(mp) => {
        let centered = final_poly.recenter(mp.centroid)
        shards.push({
          poly: centered,
          local_centroid: mp.centroid,
          mass: mp.volume * density,
          inertia_local: mp.inertia_local,
        })
      }
      None => ()
    }
  }
  shards
}
