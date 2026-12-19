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

pub fn Vec3::min(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: if self.x < o.x { self.x } else { o.x },
    y: if self.y < o.y { self.y } else { o.y },
    z: if self.z < o.z { self.z } else { o.z },
  }
}

pub fn Vec3::max(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: if self.x > o.x { self.x } else { o.x },
    y: if self.y > o.y { self.y } else { o.y },
    z: if self.z > o.z { self.z } else { o.z },
  }
}

pub struct Mat4 {
  m : Array[Double] // 16 elements row-major
}

pub fn Mat4::identity() -> Mat4 {
  {
    m: [
      1.0, 0.0, 0.0, 0.0,
      0.0, 1.0, 0.0, 0.0,
      0.0, 0.0, 1.0, 0.0,
      0.0, 0.0, 0.0, 1.0,
    ],
  }
}

pub fn Mat4::trs(t : Vec3, rot_y_deg : Double, s : Vec3) -> Mat4 {
  let rad = rot_y_deg * 3.141592653589793 / 180.0
  let c = @math.cos(rad)
  let sn = @math.sin(rad)
  {
    m: [
      c * s.x,  0.0, sn * s.z, t.x,
      0.0,      s.y, 0.0,      t.y,
      -sn * s.x, 0.0, c * s.z, t.z,
      0.0,      0.0, 0.0,      1.0,
    ],
  }
}

pub fn Mat4::mul(self : Mat4, b : Mat4) -> Mat4 {
  let out = Array::make(16, 0.0)
  for r = 0; r < 4; r = r + 1 {
    for c = 0; c < 4; c = c + 1 {
      let mut acc = 0.0
      for k = 0; k < 4; k = k + 1 {
        acc = acc + self.m[r * 4 + k] * b.m[k * 4 + c]
      }
      out[r * 4 + c] = acc
    }
  }
  { m: out }
}

pub fn Mat4::transform_point(self : Mat4, p : Vec3) -> Vec3 {
  let x = self.m[0] * p.x + self.m[1] * p.y + self.m[2] * p.z + self.m[3]
  let y = self.m[4] * p.x + self.m[5] * p.y + self.m[6] * p.z + self.m[7]
  let z = self.m[8] * p.x + self.m[9] * p.y + self.m[10] * p.z + self.m[11]
  { x, y, z }
}

pub struct BBox3 {
  lo : Vec3
  hi : Vec3
}

pub fn BBox3::empty() -> BBox3 {
  {
    lo: Vec3::new(1.0e18, 1.0e18, 1.0e18),
    hi: Vec3::new(-1.0e18, -1.0e18, -1.0e18),
  }
}

pub fn BBox3::expand(self : BBox3, p : Vec3) -> BBox3 {
  { lo: self.lo.min(p), hi: self.hi.max(p) }
}

pub fn BBox3::merge(self : BBox3, o : BBox3) -> BBox3 {
  { lo: self.lo.min(o.lo), hi: self.hi.max(o.hi) }
}

#derive(Eq)
pub enum Specifier {
  Def
  Over
  Class
}

#derive(Eq)
pub enum BindStrength {
  FallbackWeaker
  WeakerThanDescendants
  StrongerThanDescendants
}

pub enum AttrValue {
  VFloat(Double)
  VVec3(Vec3)
  VInt(Int)
  VTimeSamples(Array[(Double, Vec3)])
}

pub struct ArcRef {
  target_layer : String
  target_path : String
  is_payload : Bool
}

pub struct VariantBranch {
  name : String
  spec : PrimSpec
}

pub struct VariantSetSpec {
  set_name : String
  branches : Array[VariantBranch]
}

pub struct PrimSpec {
  name : String
  specifier : Specifier
  type_name : String
  active : Bool?
  references : Array[ArcRef]
  inherits : Array[String]
  specializes : Array[String]
  relocates : Array[(String, String)]
  variant_selections : Array[(String, String)]
  variant_sets : Array[VariantSetSpec]
  attrs : Array[(String, AttrValue)]
  mat_binding : (String, BindStrength)?
  children : Array[PrimSpec]
}

pub fn PrimSpec::new(name : String, specifier : Specifier, type_name : String) -> PrimSpec {
  {
    name,
    specifier,
    type_name,
    active: None,
    references: [],
    inherits: [],
    specializes: [],
    relocates: [],
    variant_selections: [],
    variant_sets: [],
    attrs: [],
    mat_binding: None,
    children: [],
  }
}

pub struct SdfLayer {
  id : String
  sublayers : Array[String]
  root_prims : Array[PrimSpec]
}
