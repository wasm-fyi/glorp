// GC cloth mesh, spring topology, and attachment geodesic node definitions

pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

pub fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

pub fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

pub fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

pub fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

pub fn Vec3::len_sq(self : Vec3) -> Double {
  self.x * self.x + self.y * self.y + self.z * self.z
}

pub fn Vec3::len(self : Vec3) -> Double {
  self.len_sq().sqrt()
}

pub struct Spring {
  a : Int
  b : Int
  rest : Double
  compliance : Double
}

pub struct AdjEdge {
  to : Int
  dist : Double
}

pub struct GeodesicNode {
  mut anchor : Int
  mut parent : Int
  mut geo_dist : Double
  mut parent_dist : Double
  mut depth : Int
}

pub struct ClothMesh {
  cols : Int
  rows : Int
  n : Int
  pos : Array[Vec3]
  prev_pos : Array[Vec3]
  vel : Array[Vec3]
  inv_mass : Array[Double]
  pinned : Array[Bool]
  springs : Array[Spring]
  adj : Array[Array[AdjEdge]]
  geo : Array[GeodesicNode]
  topo_order : Array[Int]
  has_capsule : Bool
  cap_a : Vec3
  cap_b : Vec3
  cap_r : Double
}

fn add_spring(
  springs : Array[Spring],
  pos : Array[Vec3],
  a : Int,
  b : Int,
  compliance : Double
) -> Unit {
  let d = pos[b].sub(pos[a]).len()
  springs.push({ a, b, rest: d, compliance })
}

fn add_adj(adj : Array[Array[AdjEdge]], pos : Array[Vec3], a : Int, b : Int) -> Unit {
  let d = pos[b].sub(pos[a]).len()
  adj[a].push({ to: b, dist: d })
  adj[b].push({ to: a, dist: d })
}

/// Builds a high-resolution curved hero cape (30 x 22 = 660 particles) pinned at collar clasps
/// with structural, shear, and bending springs plus a torso collision capsule.
pub fn build_hero_cape() -> ClothMesh {
  let cols = 30
  let rows = 22
  let n = cols * rows
  let pos : Array[Vec3] = Array::make(n, Vec3::new(0.0, 0.0, 0.0))
  let prev_pos : Array[Vec3] = Array::make(n, Vec3::new(0.0, 0.0, 0.0))
  let vel : Array[Vec3] = Array::make(n, Vec3::new(0.0, 0.0, 0.0))
  let inv_mass : Array[Double] = Array::make(n, 1.0)
  let pinned : Array[Bool] = Array::make(n, false)
  let adj : Array[Array[AdjEdge]] = Array::makei(n, fn(_i) { [] })
  let geo : Array[GeodesicNode] = Array::makei(n, fn(_i) {
    { anchor: -1, parent: -1, geo_dist: 1.0e18, parent_dist: 0.0, depth: 0 }
  })

  for r = 0; r < rows; r = r + 1 {
    let v_t = r.to_double() / (rows - 1).to_double()
    // Flare out slightly from shoulders to hem
    let width = 1.15 + 0.65 * v_t
    let arch_r = 0.42 + 0.25 * v_t
    for c = 0; c < cols; c = c + 1 {
      let u_t = c.to_double() / (cols - 1).to_double() - 0.5
      let theta = u_t * 1.45
      let x = width * @math.sin(theta)
      let y = 2.2 - 1.95 * v_t
      let z = -arch_r * @math.cos(theta) - 0.12 * v_t
      let idx = r * cols + c
      let p = Vec3::new(x, y, z)
      pos[idx] = p
      prev_pos[idx] = p
      // Taper mass slightly toward bottom hem
      inv_mass[idx] = 1.0 / (0.045 * (1.0 - 0.25 * v_t))
    }
  }

  // Pin collar clasps (row 0 at left shoulder, center neck, right shoulder, plus intermediate eyelets)
  let pins = [2, 8, 14, 15, 21, 27]
  for i = 0; i < pins.length(); i = i + 1 {
    let idx = pins[i]
    pinned[idx] = true
    inv_mass[idx] = 0.0
  }

  let springs : Array[Spring] = []
  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      let i = r * cols + c
      if c + 1 < cols {
        let j = r * cols + (c + 1)
        add_spring(springs, pos, i, j, 0.0005)
        add_adj(adj, pos, i, j)
      }
      if r + 1 < rows {
        let j = (r + 1) * cols + c
        add_spring(springs, pos, i, j, 0.0005)
        add_adj(adj, pos, i, j)
      }
      // Shear springs + surface geodesic diagonals
      if c + 1 < cols && r + 1 < rows {
        let j1 = (r + 1) * cols + (c + 1)
        add_spring(springs, pos, i, j1, 0.002)
        add_adj(adj, pos, i, j1)
        let i_r = r * cols + (c + 1)
        let j_l = (r + 1) * cols + c
        add_spring(springs, pos, i_r, j_l, 0.002)
        add_adj(adj, pos, i_r, j_l)
      }
      // Bending springs (2-hop)
      if c + 2 < cols {
        add_spring(springs, pos, i, r * cols + (c + 2), 0.025)
      }
      if r + 2 < rows {
        add_spring(springs, pos, i, (r + 2) * cols + c, 0.025)
      }
    }
  }

  {
    cols,
    rows,
    n,
    pos,
    prev_pos,
    vel,
    inv_mass,
    pinned,
    springs,
    adj,
    geo,
    topo_order: [],
    has_capsule: true,
    cap_a: Vec3::new(0.0, 2.05, 0.08),
    cap_b: Vec3::new(0.0, 0.95, 0.05),
    cap_r: 0.34,
  }
}

/// Builds a high-resolution pennant flag (34 x 18 = 612 particles) pinned along the left mast edge.
pub fn build_pennant_flag() -> ClothMesh {
  let cols = 34
  let rows = 18
  let n = cols * rows
  let pos : Array[Vec3] = Array::make(n, Vec3::new(0.0, 0.0, 0.0))
  let prev_pos : Array[Vec3] = Array::make(n, Vec3::new(0.0, 0.0, 0.0))
  let vel : Array[Vec3] = Array::make(n, Vec3::new(0.0, 0.0, 0.0))
  let inv_mass : Array[Double] = Array::make(n, 1.0)
  let pinned : Array[Bool] = Array::make(n, false)
  let adj : Array[Array[AdjEdge]] = Array::makei(n, fn(_i) { [] })
  let geo : Array[GeodesicNode] = Array::makei(n, fn(_i) {
    { anchor: -1, parent: -1, geo_dist: 1.0e18, parent_dist: 0.0, depth: 0 }
  })

  for r = 0; r < rows; r = r + 1 {
    let v_t = r.to_double() / (rows - 1).to_double()
    for c = 0; c < cols; c = c + 1 {
      let u_t = c.to_double() / (cols - 1).to_double()
      let taper = 1.0 - 0.32 * u_t
      let x = 2.6 * u_t
      let y = 2.5 - (1.25 * (0.5 + (v_t - 0.5) * taper))
      let z = 0.04 * @math.sin(u_t * 6.0)
      let idx = r * cols + c
      let p = Vec3::new(x, y, z)
      pos[idx] = p
      prev_pos[idx] = p
      inv_mass[idx] = 1.0 / 0.035
    }
  }

  // Pin mast grommets at column 0
  let grommets = [0, 5, 12, 17]
  for i = 0; i < grommets.length(); i = i + 1 {
    let idx = grommets[i] * cols
    pinned[idx] = true
    inv_mass[idx] = 0.0
  }

  let springs : Array[Spring] = []
  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      let i = r * cols + c
      if c + 1 < cols {
        let j = r * cols + (c + 1)
        add_spring(springs, pos, i, j, 0.0004)
        add_adj(adj, pos, i, j)
      }
      if r + 1 < rows {
        let j = (r + 1) * cols + c
        add_spring(springs, pos, i, j, 0.0004)
        add_adj(adj, pos, i, j)
      }
      if c + 1 < cols && r + 1 < rows {
        let j1 = (r + 1) * cols + (c + 1)
        add_spring(springs, pos, i, j1, 0.0015)
        add_adj(adj, pos, i, j1)
        let i_r = r * cols + (c + 1)
        let j_l = (r + 1) * cols + c
        add_spring(springs, pos, i_r, j_l, 0.0015)
        add_adj(adj, pos, i_r, j_l)
      }
      if c + 2 < cols {
        add_spring(springs, pos, i, r * cols + (c + 2), 0.02)
      }
      if r + 2 < rows {
        add_spring(springs, pos, i, (r + 2) * cols + c, 0.02)
      }
    }
  }

  {
    cols,
    rows,
    n,
    pos,
    prev_pos,
    vel,
    inv_mass,
    pinned,
    springs,
    adj,
    geo,
    topo_order: [],
    has_capsule: false,
    cap_a: Vec3::new(0.0, 0.0, 0.0),
    cap_b: Vec3::new(0.0, 0.0, 0.0),
    cap_r: 0.0,
  }
}
