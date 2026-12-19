///| Branch-hinted Wasm 3.0 plane classification helpers from bsp_hints.wat
extern "wasm" fn bsp_classify_dist(d : Double, eps : Double) -> Int = "env" "bsp_classify_dist"

///|
extern "wasm" fn bsp_is_non_spanning(ptype : Int) -> Int = "env" "bsp_is_non_spanning"

///|
pub let cls_coplanar : Int = 0

///|
pub let cls_front : Int = 1

///|
pub let cls_back : Int = 2

///|
pub let cls_spanning : Int = 3

///|
pub let plane_eps : Double = 1.0e-6

///| 3D Vertex / Vector
pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

///|
pub fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

///|
pub fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

///|
pub fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

///|
pub fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

///|
pub fn Vec3::neg(self : Vec3) -> Vec3 {
  { x: -self.x, y: -self.y, z: -self.z }
}

///|
pub fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

///|
pub fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

///|
pub fn Vec3::lerp(self : Vec3, o : Vec3, t : Double) -> Vec3 {
  {
    x: self.x + (o.x - self.x) * t,
    y: self.y + (o.y - self.y) * t,
    z: self.z + (o.z - self.z) * t,
  }
}

///|
pub fn Vec3::normalize(self : Vec3) -> Vec3 {
  let len = (self.x * self.x + self.y * self.y + self.z * self.z).sqrt()
  if len > 1.0e-14 {
    self.scale(1.0 / len)
  } else {
    { x: 0.0, y: 0.0, z: 1.0 }
  }
}

///| Splitting plane: normal . p = w
pub struct Plane {
  normal : Vec3
  w : Double
}

///|
pub fn Plane::from_points(a : Vec3, b : Vec3, c : Vec3) -> Plane {
  let n = b.sub(a).cross(c.sub(a)).normalize()
  { normal: n, w: n.dot(a) }
}

///|
pub fn Plane::flip(self : Plane) -> Plane {
  { normal: self.normal.neg(), w: -self.w }
}

///| Convex 3D polygon with coplanar support plane
pub struct Polygon {
  verts : Array[Vec3]
  plane : Plane
  tag : Int
}

///|
pub fn Polygon::new(verts : Array[Vec3], tag : Int) -> Polygon {
  let plane = Plane::from_points(verts[0], verts[1], verts[2])
  { verts, plane, tag }
}

///|
pub fn Polygon::flip(self : Polygon) -> Polygon {
  let n = self.verts.length()
  let rev : Array[Vec3] = Array::makei(n, fn(i) { self.verts[n - 1 - i] })
  { verts: rev, plane: self.plane.flip(), tag: self.tag }
}

///| Classify a polygon against a splitting plane (without allocating split polygons)
pub fn classify_polygon(plane : Plane, poly : Polygon) -> Int {
  let mut ptype = 0
  for i = 0; i < poly.verts.length(); i = i + 1 {
    let d = plane.normal.dot(poly.verts[i]) - plane.w
    let t = bsp_classify_dist(d, plane_eps)
    ptype = ptype | t
  }
  ptype
}

///| Split `poly` against `plane`, appending into coplanar_front/coplanar_back/front/back
pub fn split_polygon(
  plane : Plane,
  poly : Polygon,
  coplanar_front : Array[Polygon],
  coplanar_back : Array[Polygon],
  front : Array[Polygon],
  back : Array[Polygon],
) -> Unit {
  let mut ptype = 0
  let n = poly.verts.length()
  let types : Array[Int] = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    let d = plane.normal.dot(poly.verts[i]) - plane.w
    let t = bsp_classify_dist(d, plane_eps)
    types[i] = t
    ptype = ptype | t
  }

  if bsp_is_non_spanning(ptype) != 0 {
    if ptype == cls_coplanar {
      if plane.normal.dot(poly.plane.normal) > 0.0 {
        coplanar_front.push(poly)
      } else {
        coplanar_back.push(poly)
      }
    } else if ptype == cls_front {
      front.push(poly)
    } else {
      back.push(poly)
    }
    return
  }

  // Spanning polygon: clip edges into convex front and back sub-polygons
  let f : Array[Vec3] = []
  let b : Array[Vec3] = []
  for i = 0; i < n; i = i + 1 {
    let j = (i + 1) % n
    let ti = types[i]
    let tj = types[j]
    let vi = poly.verts[i]
    let vj = poly.verts[j]
    if ti != cls_back {
      f.push(vi)
    }
    if ti != cls_front {
      b.push(vi)
    }
    if (ti | tj) == cls_spanning {
      let denom = plane.normal.dot(vj.sub(vi))
      let t = if denom.abs() > 1.0e-14 {
        (plane.w - plane.normal.dot(vi)) / denom
      } else {
        0.5
      }
      let v = vi.lerp(vj, t)
      f.push(v)
      b.push(v)
    }
  }
  if f.length() >= 3 {
    front.push({ verts: f, plane: poly.plane, tag: poly.tag })
  }
  if b.length() >= 3 {
    back.push({ verts: b, plane: poly.plane, tag: poly.tag })
  }
}
