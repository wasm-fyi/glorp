///| 3D Euclidean vector type (GC struct in Wasm-GC)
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
pub fn Vec3::zero() -> Vec3 {
  { x: 0.0, y: 0.0, z: 0.0 }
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
pub fn Vec3::norm2(self : Vec3) -> Double {
  self.x * self.x + self.y * self.y + self.z * self.z
}

///|
pub fn Vec3::norm(self : Vec3) -> Double {
  self.norm2().sqrt()
}

///| Bound or wake quadrilateral vortex ring panel
pub struct VortexRing {
  mut p0 : Vec3
  mut p1 : Vec3
  mut p2 : Vec3
  mut p3 : Vec3
  mut colloc : Vec3
  mut normal : Vec3
  mut area : Double
  mut gamma : Double
  mut prev_gamma : Double
}

///| Shed wake row containing spanwise vortex rings and mutable trailing-edge nodes
pub struct WakeRow {
  rings : Array[VortexRing]
  nodes : Array[Vec3]
}

///| Flapping/pitching wing aerodynamic configuration
pub struct WingConfig {
  nc : Int
  ns : Int
  chord : Double
  span : Double
  u_inf : Double
  pitch_amp : Double
  plunge_amp : Double
  flap_amp : Double
  reduced_freq : Double
  camber : Double
  is_rotor : Bool
}

///| Simulation summary diagnostics
pub struct AeroMetrics {
  cl_mean : Double
  cd_mean : Double
  cl_peak : Double
  wake_height : Double
  total_circ : Double
}
