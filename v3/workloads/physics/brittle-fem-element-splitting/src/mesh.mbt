// ============================================================================
// Adaptive WasmGC Tetrahedral Mesh Topology & Procedural Mesh Builders
// ============================================================================

pub struct Material {
  youngs : Double
  poisson : Double
  density : Double
  toughness : Double
  damping : Double
  lambda : Double
  mu : Double
}

pub fn Material::new(
  youngs : Double,
  poisson : Double,
  density : Double,
  toughness : Double,
  damping : Double,
) -> Material {
  let mu = youngs / (2.0 * (1.0 + poisson))
  let lambda = youngs * poisson / ((1.0 + poisson) * (1.0 - 2.0 * poisson))
  { youngs, poisson, density, toughness, damping, lambda, mu }
}

pub struct Node {
  id : Int
  orig_id : Int
  mut pos : Vec3
  rest_pos : Vec3
  mut vel : Vec3
  mut force : Vec3
  mut mass : Double
  fixed : Bool
  crack_gen : Int
  incident_tets : Array[Int]
}

pub struct Tet {
  id : Int
  mut n0 : Int
  mut n1 : Int
  mut n2 : Int
  mut n3 : Int
  dm_inv : Mat3
  rest_vol : Double
  mut active : Bool
  mut stress : SymMat3
  mut max_principal : Double
  mut strain_energy : Double
  crack_gen : Int
}

pub struct TetMesh {
  nodes : Array[Node]
  tets : Array[Tet]
  material : Material
  mut crack_area : Double
  mut nodes_split : Int
  mut tets_subdivided : Int
  mut edges_cut : Int
  mut max_crack_gen : Int
}

pub fn TetMesh::new(material : Material) -> TetMesh {
  {
    nodes: [],
    tets: [],
    material,
    crack_area: 0.0,
    nodes_split: 0,
    tets_subdivided: 0,
    edges_cut: 0,
    max_crack_gen: 0,
  }
}

pub fn TetMesh::add_node(
  self : TetMesh,
  pos : Vec3,
  rest_pos : Vec3,
  vel : Vec3,
  fixed : Bool,
  crack_gen : Int,
  orig_id : Int,
) -> Int {
  let id = self.nodes.length()
  let oid = if orig_id < 0 { id } else { orig_id }
  self.nodes.push({
    id,
    orig_id: oid,
    pos,
    rest_pos,
    vel,
    force: Vec3::zero(),
    mass: 0.0,
    fixed,
    crack_gen,
    incident_tets: [],
  })
  id
}

/// Adds a positively-oriented tetrahedron and computes rest inverse Dm^{-1} and V0.
/// Returns tet id or -1 if degenerate (zero volume).
pub fn TetMesh::add_tet(
  self : TetMesh,
  a : Int,
  b : Int,
  c : Int,
  d : Int,
  crack_gen : Int,
) -> Int {
  if a == b || a == c || a == d || b == c || b == d || c == d {
    return -1
  }
  let p0 = self.nodes[a].rest_pos
  let p1 = self.nodes[b].rest_pos
  let mut p2 = self.nodes[c].rest_pos
  let mut p3 = self.nodes[d].rest_pos
  let n1 = b
  let mut n2 = c
  let mut n3 = d

  let mut dm = Mat3::from_cols(p1.sub(p0), p2.sub(p0), p3.sub(p0))
  let mut det = dm.det()
  if det < 0.0 {
    // Flip winding to guarantee positive rest volume
    let tmp = n2
    n2 = n3
    n3 = tmp
    let tp = p2
    p2 = p3
    p3 = tp
    dm = Mat3::from_cols(p1.sub(p0), p2.sub(p0), p3.sub(p0))
    det = -det
  }
  let vol = det / 6.0
  if vol < 1.0e-11 {
    return -1
  }
  match dm.try_invert() {
    None => -1
    Some(dm_inv) => {
      let id = self.tets.length()
      self.tets.push({
        id,
        n0: a,
        n1,
        n2,
        n3,
        dm_inv,
        rest_vol: vol,
        active: true,
        stress: SymMat3::zero(),
        max_principal: 0.0,
        strain_energy: 0.0,
        crack_gen,
      })
      self.nodes[a].incident_tets.push(id)
      self.nodes[n1].incident_tets.push(id)
      self.nodes[n2].incident_tets.push(id)
      self.nodes[n3].incident_tets.push(id)
      let _ = p1
      id
    }
  }
}

pub fn Tet::has_node(self : Tet, nid : Int) -> Bool {
  self.n0 == nid || self.n1 == nid || self.n2 == nid || self.n3 == nid
}

pub fn Tet::replace_node(self : Tet, old_id : Int, new_id : Int) -> Unit {
  if self.n0 == old_id {
    self.n0 = new_id
  } else if self.n1 == old_id {
    self.n1 = new_id
  } else if self.n2 == old_id {
    self.n2 = new_id
  } else if self.n3 == old_id {
    self.n3 = new_id
  }
}

pub fn Tet::other_nodes(self : Tet, nid : Int) -> (Int, Int, Int) {
  if self.n0 == nid {
    (self.n1, self.n2, self.n3)
  } else if self.n1 == nid {
    (self.n0, self.n2, self.n3)
  } else if self.n2 == nid {
    (self.n0, self.n1, self.n3)
  } else {
    (self.n0, self.n1, self.n2)
  }
}

pub fn TetMesh::recompute_masses(self : TetMesh) -> Unit {
  for i = 0; i < self.nodes.length(); i = i + 1 {
    self.nodes[i].mass = 0.0
  }
  let rho = self.material.density
  for t_id = 0; t_id < self.tets.length(); t_id = t_id + 1 {
    let t = self.tets[t_id]
    if !t.active {
      continue
    }
    let m4 = 0.25 * rho * t.rest_vol
    self.nodes[t.n0].mass = self.nodes[t.n0].mass + m4
    self.nodes[t.n1].mass = self.nodes[t.n1].mass + m4
    self.nodes[t.n2].mass = self.nodes[t.n2].mass + m4
    self.nodes[t.n3].mass = self.nodes[t.n3].mass + m4
  }
  // Ensure minimum numerical mass floor for isolated/tiny sliver nodes
  for i = 0; i < self.nodes.length(); i = i + 1 {
    if self.nodes[i].mass < 1.0e-7 {
      self.nodes[i].mass = 1.0e-7
    }
  }
}

pub fn TetMesh::active_tet_count(self : TetMesh) -> Int {
  let mut cnt = 0
  for i = 0; i < self.tets.length(); i = i + 1 {
    if self.tets[i].active {
      cnt = cnt + 1
    }
  }
  cnt
}

pub struct FragmentStats {
  fragment_count : Int
  largest_frag_tets : Int
  smallest_frag_tets : Int
  total_active_vol : Double
}

/// Counts disconnected solid fragments via BFS over vertex-adjacent active tetrahedra
/// using @deque.Deque.
pub fn TetMesh::analyze_fragments(self : TetMesh) -> FragmentStats {
  let nt = self.tets.length()
  let visited = Array::make(nt, false)
  let q : @deque.Deque[Int] = @deque.Deque([])
  let mut frag_count = 0
  let mut largest = 0
  let mut smallest = nt + 1
  let mut total_vol = 0.0

  for start = 0; start < nt; start = start + 1 {
    if !self.tets[start].active || visited[start] {
      continue
    }
    frag_count = frag_count + 1
    visited[start] = true
    q.push_back(start)
    let mut size = 0

    while !q.is_empty() {
      let tid = q.pop_front().unwrap()
      size = size + 1
      let t = self.tets[tid]
      total_vol = total_vol + t.rest_vol
      let verts = [t.n0, t.n1, t.n2, t.n3]
      for k = 0; k < 4; k = k + 1 {
        let inc = self.nodes[verts[k]].incident_tets
        for j = 0; j < inc.length(); j = j + 1 {
          let nb = inc[j]
          if self.tets[nb].active && !visited[nb] {
            visited[nb] = true
            q.push_back(nb)
          }
        }
      }
    }

    if size > largest {
      largest = size
    }
    if size < smallest {
      smallest = size
    }
  }

  if frag_count == 0 {
    smallest = 0
  }
  {
    fragment_count: frag_count,
    largest_frag_tets: largest,
    smallest_frag_tets: smallest,
    total_active_vol: total_vol,
  }
}

/// Builds a conforming 3D tetrahedral mesh on an (nx x ny x nz) grid of hexahedra
/// using alternating-parity 5-tet decomposition. `keep_cell` and `is_fixed` are
/// typed function references allowing pre-notched geometries & boundary clamping.
pub fn build_box_tet_mesh(
  nx : Int,
  ny : Int,
  nz : Int,
  lx : Double,
  ly : Double,
  lz : Double,
  mat : Material,
  keep_cell : (Int, Int, Int) -> Bool,
  is_fixed : (Int, Int, Int) -> Bool,
) -> TetMesh {
  let mesh = TetMesh::new(mat)
  let dx = lx / nx.to_double()
  let dy = ly / ny.to_double()
  let dz = lz / nz.to_double()

  let stride_y = nx + 1
  let stride_z = (nx + 1) * (ny + 1)
  let node_id = fn(ix : Int, iy : Int, iz : Int) -> Int {
    iz * stride_z + iy * stride_y + ix
  }

  for iz = 0; iz <= nz; iz = iz + 1 {
    for iy = 0; iy <= ny; iy = iy + 1 {
      for ix = 0; ix <= nx; ix = ix + 1 {
        let p = Vec3::new(
          ix.to_double() * dx - 0.5 * lx,
          iy.to_double() * dy - 0.5 * ly,
          iz.to_double() * dz - 0.5 * lz,
        )
        let _ = mesh.add_node(p, p, Vec3::zero(), is_fixed(ix, iy, iz), 0, -1)
      }
    }
  }

  for iz = 0; iz < nz; iz = iz + 1 {
    for iy = 0; iy < ny; iy = iy + 1 {
      for ix = 0; ix < nx; ix = ix + 1 {
        if !keep_cell(ix, iy, iz) {
          continue
        }
        let v000 = node_id(ix, iy, iz)
        let v100 = node_id(ix + 1, iy, iz)
        let v010 = node_id(ix, iy + 1, iz)
        let v110 = node_id(ix + 1, iy + 1, iz)
        let v001 = node_id(ix, iy, iz + 1)
        let v101 = node_id(ix + 1, iy, iz + 1)
        let v011 = node_id(ix, iy + 1, iz + 1)
        let v111 = node_id(ix + 1, iy + 1, iz + 1)

        if (ix + iy + iz) % 2 == 0 {
          let _ = mesh.add_tet(v000, v100, v110, v101, 0)
          let _ = mesh.add_tet(v000, v110, v010, v011, 0)
          let _ = mesh.add_tet(v000, v001, v101, v011, 0)
          let _ = mesh.add_tet(v111, v110, v101, v011, 0)
          let _ = mesh.add_tet(v000, v110, v101, v011, 0)
        } else {
          let _ = mesh.add_tet(v100, v110, v010, v111, 0)
          let _ = mesh.add_tet(v000, v100, v010, v001, 0)
          let _ = mesh.add_tet(v100, v101, v001, v111, 0)
          let _ = mesh.add_tet(v010, v011, v001, v111, 0)
          let _ = mesh.add_tet(v100, v010, v001, v111, 0)
        }
      }
    }
  }

  mesh.recompute_masses()
  mesh
}
