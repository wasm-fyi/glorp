pub struct ConvexPolytope {
  local_verts : Array[Vec3]
  face_normals : Array[Vec3]
  edge_dirs : Array[Vec3]
  mut pos : Vec3
  mut vel : Vec3
  mut rot : Vec3
  radius_bound : Double
}

pub fn ConvexPolytope::new(
  local_verts : Array[Vec3],
  face_normals : Array[Vec3],
  edge_dirs : Array[Vec3],
  pos : Vec3,
  vel : Vec3,
  rot : Vec3,
) -> ConvexPolytope {
  let mut max_r = 0.0
  for i = 0; i < local_verts.length(); i = i + 1 {
    let r = local_verts[i].norm()
    if r > max_r { max_r = r }
  }
  { local_verts, face_normals, edge_dirs, pos, vel, rot, radius_bound: max_r }
}

pub fn make_truncated_octahedron(scale : Double, pos : Vec3, vel : Vec3, rot : Vec3) -> ConvexPolytope {
  // All permutations of (0, +-1, +-2) normalized by 1/sqrt(5) * scale
  let verts : Array[Vec3] = []
  let inv = scale / 5.0.sqrt()
  let perms : Array[(Double, Double, Double)] = [
    (0.0, 1.0, 2.0), (0.0, -1.0, 2.0), (0.0, 1.0, -2.0), (0.0, -1.0, -2.0),
    (0.0, 2.0, 1.0), (0.0, -2.0, 1.0), (0.0, 2.0, -1.0), (0.0, -2.0, -1.0),
    (1.0, 0.0, 2.0), (-1.0, 0.0, 2.0), (1.0, 0.0, -2.0), (-1.0, 0.0, -2.0),
    (2.0, 0.0, 1.0), (-2.0, 0.0, 1.0), (2.0, 0.0, -1.0), (-2.0, 0.0, -1.0),
    (1.0, 2.0, 0.0), (-1.0, 2.0, 0.0), (1.0, -2.0, 0.0), (-1.0, -2.0, 0.0),
    (2.0, 1.0, 0.0), (-2.0, 1.0, 0.0), (2.0, -1.0, 0.0), (-2.0, -1.0, 0.0),
  ]
  for i = 0; i < perms.length(); i = i + 1 {
    let (x, y, z) = perms[i]
    verts.push(Vec3::new(x * inv, y * inv, z * inv))
  }
  let normals : Array[Vec3] = [
    Vec3::new(1.0, 0.0, 0.0), Vec3::new(-1.0, 0.0, 0.0),
    Vec3::new(0.0, 1.0, 0.0), Vec3::new(0.0, -1.0, 0.0),
    Vec3::new(0.0, 0.0, 1.0), Vec3::new(0.0, 0.0, -1.0),
    Vec3::new(1.0, 1.0, 1.0).normalized(), Vec3::new(-1.0, 1.0, 1.0).normalized(),
    Vec3::new(1.0, -1.0, 1.0).normalized(), Vec3::new(1.0, 1.0, -1.0).normalized(),
    Vec3::new(-1.0, -1.0, 1.0).normalized(), Vec3::new(-1.0, 1.0, -1.0).normalized(),
    Vec3::new(1.0, -1.0, -1.0).normalized(), Vec3::new(-1.0, -1.0, -1.0).normalized(),
  ]
  let edges : Array[Vec3] = [
    Vec3::new(1.0, 1.0, 0.0).normalized(),
    Vec3::new(1.0, -1.0, 0.0).normalized(),
    Vec3::new(1.0, 0.0, 1.0).normalized(),
    Vec3::new(1.0, 0.0, -1.0).normalized(),
    Vec3::new(0.0, 1.0, 1.0).normalized(),
    Vec3::new(0.0, 1.0, -1.0).normalized(),
  ]
  ConvexPolytope::new(verts, normals, edges, pos, vel, rot)
}

pub fn make_icosahedron(scale : Double, pos : Vec3, vel : Vec3, rot : Vec3) -> ConvexPolytope {
  let phi = 0.5 * (1.0 + 5.0.sqrt())
  let inv = scale / (1.0 + phi * phi).sqrt()
  let raw : Array[(Double, Double, Double)] = [
    (0.0, 1.0, phi), (0.0, -1.0, phi), (0.0, 1.0, -phi), (0.0, -1.0, -phi),
    (1.0, phi, 0.0), (-1.0, phi, 0.0), (1.0, -phi, 0.0), (-1.0, -phi, 0.0),
    (phi, 0.0, 1.0), (-phi, 0.0, 1.0), (phi, 0.0, -1.0), (-phi, 0.0, -1.0),
  ]
  let verts : Array[Vec3] = []
  for i = 0; i < raw.length(); i = i + 1 {
    let (x, y, z) = raw[i]
    verts.push(Vec3::new(x * inv, y * inv, z * inv))
  }
  let normals : Array[Vec3] = [
    Vec3::new(1.0, 1.0, 1.0).normalized(), Vec3::new(-1.0, 1.0, 1.0).normalized(),
    Vec3::new(1.0, -1.0, 1.0).normalized(), Vec3::new(1.0, 1.0, -1.0).normalized(),
    Vec3::new(0.0, 1.0, phi).normalized(), Vec3::new(0.0, -1.0, phi).normalized(),
    Vec3::new(1.0, phi, 0.0).normalized(), Vec3::new(-1.0, phi, 0.0).normalized(),
    Vec3::new(phi, 0.0, 1.0).normalized(), Vec3::new(-phi, 0.0, 1.0).normalized(),
  ]
  let edges : Array[Vec3] = [
    Vec3::new(1.0, 0.0, 0.0), Vec3::new(0.0, 1.0, 0.0), Vec3::new(0.0, 0.0, 1.0),
    Vec3::new(1.0, phi, 1.0 / phi).normalized(),
    Vec3::new(-1.0, phi, 1.0 / phi).normalized(),
    Vec3::new(phi, 1.0 / phi, 1.0).normalized(),
  ]
  ConvexPolytope::new(verts, normals, edges, pos, vel, rot)
}

pub fn ConvexPolytope::world_verts(self : ConvexPolytope) -> Array[Vec3] {
  let out : Array[Vec3] = []
  for i = 0; i < self.local_verts.length(); i = i + 1 {
    let w = rotate_euler(self.local_verts[i], self.rot.x, self.rot.y, self.rot.z).add(self.pos)
    out.push(w)
  }
  out
}

pub fn ConvexPolytope::world_aabb(self : ConvexPolytope) -> Aabb {
  let r = Vec3::new(self.radius_bound, self.radius_bound, self.radius_bound)
  { min: self.pos.sub(r), max: self.pos.add(r) }
}
