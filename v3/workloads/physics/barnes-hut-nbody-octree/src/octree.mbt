pub struct Body {
  mut pos : Vec3
  mut vel : Vec3
  mut acc : Vec3
  mass : Double
}

pub fn Body::new(pos : Vec3, vel : Vec3, mass : Double) -> Body {
  { pos, vel, acc: Vec3::zero(), mass }
}

pub struct OctLeaf {
  indices : Array[Int]
  mut total_mass : Double
  mut com : Vec3
}

pub struct OctInternal {
  cx : Double
  cy : Double
  cz : Double
  half_size : Double
  mut total_mass : Double
  mut com : Vec3
  children : FixedArray[OctNode]
}

pub enum OctNode {
  Empty
  Leaf(OctLeaf)
  Internal(OctInternal)
}

pub struct TreeStats {
  mut internal_nodes : Int
  mut leaf_nodes : Int
  mut monopole_evals : Int
  mut direct_evals : Int
}

pub fn TreeStats::new() -> TreeStats {
  { internal_nodes: 0, leaf_nodes: 0, monopole_evals: 0, direct_evals: 0 }
}

fn octant_index(cx : Double, cy : Double, cz : Double, p : Vec3) -> Int {
  let mut idx = 0
  if p.x >= cx {
    idx = idx | 1
  }
  if p.y >= cy {
    idx = idx | 2
  }
  if p.z >= cz {
    idx = idx | 4
  }
  idx
}

fn child_center(cx : Double, cy : Double, cz : Double, child_half : Double, oct : Int) -> (Double, Double, Double) {
  let nx = if (oct & 1) != 0 { cx + child_half } else { cx - child_half }
  let ny = if (oct & 2) != 0 { cy + child_half } else { cy - child_half }
  let nz = if (oct & 4) != 0 { cz + child_half } else { cz - child_half }
  (nx, ny, nz)
}

fn insert_body(
  node : OctNode,
  cx : Double,
  cy : Double,
  cz : Double,
  half_size : Double,
  body_idx : Int,
  bodies : Array[Body],
  depth : Int,
) -> OctNode {
  let b = bodies[body_idx]
  match node {
    Empty => {
      Leaf({
        indices: [body_idx],
        total_mass: b.mass,
        com: b.pos,
      })
    }
    Leaf(leaf) => {
      if depth >= 26 || half_size < 1.0e-7 {
        let new_mass = leaf.total_mass + b.mass
        let inv_m = 1.0 / new_mass
        leaf.com = leaf.com.scale(leaf.total_mass).add(b.pos.scale(b.mass)).scale(inv_m)
        leaf.total_mass = new_mass
        leaf.indices.push(body_idx)
        Leaf(leaf)
      } else {
        let children : FixedArray[OctNode] = FixedArray::make(8, Empty)
        let internal : OctInternal = {
          cx,
          cy,
          cz,
          half_size,
          total_mass: 0.0,
          com: Vec3::zero(),
          children,
        }
        let ch = half_size * 0.5
        for i = 0; i < leaf.indices.length(); i = i + 1 {
          let existing_idx = leaf.indices[i]
          let ep = bodies[existing_idx].pos
          let oct = octant_index(cx, cy, cz, ep)
          let (nx, ny, nz) = child_center(cx, cy, cz, ch, oct)
          internal.children[oct] = insert_body(
            internal.children[oct],
            nx,
            ny,
            nz,
            ch,
            existing_idx,
            bodies,
            depth + 1,
          )
        }
        let oct_new = octant_index(cx, cy, cz, b.pos)
        let (nx, ny, nz) = child_center(cx, cy, cz, ch, oct_new)
        internal.children[oct_new] = insert_body(
          internal.children[oct_new],
          nx,
          ny,
          nz,
          ch,
          body_idx,
          bodies,
          depth + 1,
        )
        Internal(internal)
      }
    }
    Internal(internal) => {
      let ch = internal.half_size * 0.5
      let oct = octant_index(internal.cx, internal.cy, internal.cz, b.pos)
      let (nx, ny, nz) = child_center(internal.cx, internal.cy, internal.cz, ch, oct)
      internal.children[oct] = insert_body(
        internal.children[oct],
        nx,
        ny,
        nz,
        ch,
        body_idx,
        bodies,
        depth + 1,
      )
      Internal(internal)
    }
  }
}

fn compute_multipoles(node : OctNode, stats : TreeStats) -> (Double, Vec3) {
  match node {
    Empty => (0.0, Vec3::zero())
    Leaf(leaf) => {
      stats.leaf_nodes = stats.leaf_nodes + 1
      (leaf.total_mass, leaf.com)
    }
    Internal(internal) => {
      stats.internal_nodes = stats.internal_nodes + 1
      let mut m_sum = 0.0
      let mut weighted = Vec3::zero()
      for i = 0; i < 8; i = i + 1 {
        let (cm, ccom) = compute_multipoles(internal.children[i], stats)
        if cm > 0.0 {
          m_sum = m_sum + cm
          weighted = weighted.add(ccom.scale(cm))
        }
      }
      internal.total_mass = m_sum
      if m_sum > 0.0 {
        internal.com = weighted.scale(1.0 / m_sum)
      }
      (internal.total_mass, internal.com)
    }
  }
}

pub fn build_octree(bodies : Array[Body], stats : TreeStats) -> OctNode {
  let n = bodies.length()
  if n == 0 {
    return Empty
  }
  let mut min_x = bodies[0].pos.x
  let mut max_x = min_x
  let mut min_y = bodies[0].pos.y
  let mut max_y = min_y
  let mut min_z = bodies[0].pos.z
  let mut max_z = min_z
  for i = 1; i < n; i = i + 1 {
    let p = bodies[i].pos
    if p.x < min_x { min_x = p.x }
    if p.x > max_x { max_x = p.x }
    if p.y < min_y { min_y = p.y }
    if p.y > max_y { max_y = p.y }
    if p.z < min_z { min_z = p.z }
    if p.z > max_z { max_z = p.z }
  }
  let cx = 0.5 * (min_x + max_x)
  let cy = 0.5 * (min_y + max_y)
  let cz = 0.5 * (min_z + max_z)
  let span = max_d(max_x - min_x, max_d(max_y - min_y, max_z - min_z))
  let half_size = max_d(0.5 * span * 1.05, 1.0)

  let mut root : OctNode = Empty
  for i = 0; i < n; i = i + 1 {
    root = insert_body(root, cx, cy, cz, half_size, i, bodies, 0)
  }
  let _ = compute_multipoles(root, stats)
  root
}

fn eval_force_recursive(
  node : OctNode,
  target_idx : Int,
  pos : Vec3,
  bodies : Array[Body],
  theta2 : Double,
  eps2 : Double,
  g_const : Double,
  stats : TreeStats,
) -> (Vec3, Double) {
  match node {
    Empty => (Vec3::zero(), 0.0)
    Leaf(leaf) => {
      let mut acc = Vec3::zero()
      let mut pot = 0.0
      for i = 0; i < leaf.indices.length(); i = i + 1 {
        let j = leaf.indices[i]
        if j != target_idx {
          let other = bodies[j]
          let d = other.pos.sub(pos)
          let r2 = d.norm2() + eps2
          let inv_r = 1.0 / r2.sqrt()
          let inv_r3 = inv_r * inv_r * inv_r
          let f = g_const * other.mass * inv_r3
          acc = acc.add(d.scale(f))
          pot = pot - g_const * other.mass * inv_r
          stats.direct_evals = stats.direct_evals + 1
        }
      }
      (acc, pot)
    }
    Internal(internal) => {
      if internal.total_mass <= 0.0 {
        return (Vec3::zero(), 0.0)
      }
      let d = internal.com.sub(pos)
      let dist2 = d.norm2()
      let width = 2.0 * internal.half_size
      // Barnes-Hut opening test: (width / dist)^2 < theta^2  <=>  width^2 < theta^2 * dist^2
      if dist2 > 0.0 && width * width < theta2 * dist2 {
        let r2 = dist2 + eps2
        let inv_r = 1.0 / r2.sqrt()
        let inv_r3 = inv_r * inv_r * inv_r
        let f = g_const * internal.total_mass * inv_r3
        stats.monopole_evals = stats.monopole_evals + 1
        (d.scale(f), -g_const * internal.total_mass * inv_r)
      } else {
        let mut acc = Vec3::zero()
        let mut pot = 0.0
        for i = 0; i < 8; i = i + 1 {
          let (ca, cp) = eval_force_recursive(
            internal.children[i],
            target_idx,
            pos,
            bodies,
            theta2,
            eps2,
            g_const,
            stats,
          )
          acc = acc.add(ca)
          pot = pot + cp
        }
        (acc, pot)
      }
    }
  }
}

pub fn evaluate_forces(
  root : OctNode,
  bodies : Array[Body],
  theta : Double,
  eps : Double,
  g_const : Double,
  stats : TreeStats,
) -> Double {
  let theta2 = theta * theta
  let eps2 = eps * eps
  let mut total_pot = 0.0
  for i = 0; i < bodies.length(); i = i + 1 {
    let b = bodies[i]
    let (acc, pot_i) = eval_force_recursive(
      root,
      i,
      b.pos,
      bodies,
      theta2,
      eps2,
      g_const,
      stats,
    )
    b.acc = acc
    total_pot = total_pot + 0.5 * b.mass * pot_i
  }
  total_pot
}
