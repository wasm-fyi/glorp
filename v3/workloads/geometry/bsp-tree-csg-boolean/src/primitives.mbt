///| Axis-aligned box CSG primitive centered at (cx, cy, cz)
pub fn make_box(
  cx : Double,
  cy : Double,
  cz : Double,
  rx : Double,
  ry : Double,
  rz : Double,
  tag : Int,
) -> CsgSolid {
  let faces : Array[(Array[Int], Vec3)] = [
    ([0, 4, 6, 2], Vec3::new(-1.0, 0.0, 0.0)),
    ([1, 3, 7, 5], Vec3::new(1.0, 0.0, 0.0)),
    ([0, 1, 5, 4], Vec3::new(0.0, -1.0, 0.0)),
    ([2, 6, 7, 3], Vec3::new(0.0, 1.0, 0.0)),
    ([0, 2, 3, 1], Vec3::new(0.0, 0.0, -1.0)),
    ([4, 5, 7, 6], Vec3::new(0.0, 0.0, 1.0)),
  ]
  let polys : Array[Polygon] = []
  for f = 0; f < faces.length(); f = f + 1 {
    let (idx, _n) = faces[f]
    let verts : Array[Vec3] = Array::makei(4, fn(k) {
      let i = idx[k]
      let sx = if (i & 1) != 0 { rx } else { -rx }
      let sy = if (i & 2) != 0 { ry } else { -ry }
      let sz = if (i & 4) != 0 { rz } else { -rz }
      Vec3::new(cx + sx, cy + sy, cz + sz)
    })
    polys.push(Polygon::new(verts, tag))
  }
  CsgSolid::from_polygons(polys)
}

///| Cylinder primitive oriented along axis (0=X, 1=Y, 2=Z)
pub fn make_cylinder(
  cx : Double,
  cy : Double,
  cz : Double,
  r : Double,
  half_h : Double,
  slices : Int,
  axis : Int,
  tag : Int,
) -> CsgSolid {
  let polys : Array[Polygon] = []
  let pi2 = 2.0 * 3.14159265358979323846
  let make_pt = fn(a : Double, s : Double) -> Vec3 {
    let u = r * @math.cos(a)
    let v = r * @math.sin(a)
    if axis == 0 {
      Vec3::new(cx + s, cy + u, cz + v)
    } else if axis == 1 {
      Vec3::new(cx + v, cy + s, cz + u)
    } else {
      Vec3::new(cx + u, cy + v, cz + s)
    }
  }

  let cap_bot : Array[Vec3] = []
  let cap_top : Array[Vec3] = []
  for i = 0; i < slices; i = i + 1 {
    let a0 = (i.to_double() / slices.to_double()) * pi2
    let a1 = ((i + 1).to_double() / slices.to_double()) * pi2
    let b0 = make_pt(a0, -half_h)
    let b1 = make_pt(a1, -half_h)
    let t0 = make_pt(a0, half_h)
    let t1 = make_pt(a1, half_h)
    polys.push(Polygon::new([b0, b1, t1, t0], tag))
    cap_top.push(t0)
  }
  for i = 0; i < slices; i = i + 1 {
    let ri = slices - 1 - i
    let a = (ri.to_double() / slices.to_double()) * pi2
    cap_bot.push(make_pt(a, -half_h))
  }
  polys.push(Polygon::new(cap_bot, tag))
  polys.push(Polygon::new(cap_top, tag))
  CsgSolid::from_polygons(polys)
}

///| Geodesic icosphere primitive (1 subdivision = 80 triangles)
pub fn make_icosphere(
  cx : Double,
  cy : Double,
  cz : Double,
  r : Double,
  tag : Int,
) -> CsgSolid {
  let phi = (1.0 + 5.0.sqrt()) * 0.5
  let raw_v : Array[Vec3] = [
    Vec3::new(-1.0, phi, 0.0), Vec3::new(1.0, phi, 0.0),
    Vec3::new(-1.0, -phi, 0.0), Vec3::new(1.0, -phi, 0.0),
    Vec3::new(0.0, -1.0, phi), Vec3::new(0.0, 1.0, phi),
    Vec3::new(0.0, -1.0, -phi), Vec3::new(0.0, 1.0, -phi),
    Vec3::new(phi, 0.0, -1.0), Vec3::new(phi, 0.0, 1.0),
    Vec3::new(-phi, 0.0, -1.0), Vec3::new(-phi, 0.0, 1.0),
  ]
  let verts = raw_v.map(fn(v) { v.normalize() })
  let faces : Array[(Int, Int, Int)] = [
    (0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11),
    (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
    (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9),
    (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1),
  ]

  let center = Vec3::new(cx, cy, cz)
  let polys : Array[Polygon] = []
  for i = 0; i < faces.length(); i = i + 1 {
    let (i0, i1, i2) = faces[i]
    let v0 = verts[i0]
    let v1 = verts[i1]
    let v2 = verts[i2]
    let m01 = v0.add(v1).normalize()
    let m12 = v1.add(v2).normalize()
    let m20 = v2.add(v0).normalize()
    let tris = [
      (v0, m01, m20),
      (v1, m12, m01),
      (v2, m20, m12),
      (m01, m12, m20),
    ]
    for k = 0; k < 4; k = k + 1 {
      let (a, b, c) = tris[k]
      polys.push(Polygon::new([
        center.add(a.scale(r)),
        center.add(b.scale(r)),
        center.add(c.scale(r)),
      ], tag))
    }
  }
  CsgSolid::from_polygons(polys)
}

///| Regular octahedron primitive
pub fn make_octahedron(cx : Double, cy : Double, cz : Double, r : Double, tag : Int) -> CsgSolid {
  let c = Vec3::new(cx, cy, cz)
  let xp = c.add(Vec3::new(r, 0.0, 0.0))
  let xm = c.add(Vec3::new(-r, 0.0, 0.0))
  let yp = c.add(Vec3::new(0.0, r, 0.0))
  let ym = c.add(Vec3::new(0.0, -r, 0.0))
  let zp = c.add(Vec3::new(0.0, 0.0, r))
  let zm = c.add(Vec3::new(0.0, 0.0, -r))
  let tris = [
    (xp, yp, zp), (zp, yp, xm), (xm, yp, zm), (zm, yp, xp),
    (zp, ym, xp), (xm, ym, zp), (zm, ym, xm), (xp, ym, zm),
  ]
  let polys : Array[Polygon] = []
  for i = 0; i < tris.length(); i = i + 1 {
    let (a, b, d) = tris[i]
    polys.push(Polygon::new([a, b, d], tag))
  }
  CsgSolid::from_polygons(polys)
}

///| Compute signed volume (via divergence theorem) and total surface area of a closed CSG solid
pub fn solid_volume_and_area(solid : CsgSolid) -> (Double, Double) {
  let mut vol6 = 0.0
  let mut area = 0.0
  for i = 0; i < solid.polygons.length(); i = i + 1 {
    let vs = solid.polygons[i].verts
    if vs.length() < 3 { continue }
    let v0 = vs[0]
    for k = 1; k + 1 < vs.length(); k = k + 1 {
      let v1 = vs[k]
      let v2 = vs[k + 1]
      vol6 = vol6 + v0.dot(v1.cross(v2))
      area = area + 0.5 * v1.sub(v0).cross(v2.sub(v0)).norm_approx()
    }
  }
  (vol6 / 6.0, area)
}

///|
fn Vec3::norm_approx(self : Vec3) -> Double {
  (self.x * self.x + self.y * self.y + self.z * self.z).sqrt()
}
