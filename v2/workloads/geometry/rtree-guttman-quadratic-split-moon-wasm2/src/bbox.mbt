pub struct Box3 {
  min_x : Double
  min_y : Double
  min_z : Double
  max_x : Double
  max_y : Double
  max_z : Double
}

pub fn Box3::empty() -> Box3 {
  {
    min_x: 1.0e30,
    min_y: 1.0e30,
    min_z: 1.0e30,
    max_x: -1.0e30,
    max_y: -1.0e30,
    max_z: -1.0e30,
  }
}

pub fn Box3::volume(self : Box3) -> Double {
  let dx = self.max_x - self.min_x
  let dy = self.max_y - self.min_y
  let dz = self.max_z - self.min_z
  if dx <= 0.0 || dy <= 0.0 || dz <= 0.0 {
    0.0
  } else {
    dx * dy * dz
  }
}

pub fn Box3::union(self : Box3, other : Box3) -> Box3 {
  {
    min_x: if self.min_x < other.min_x { self.min_x } else { other.min_x },
    min_y: if self.min_y < other.min_y { self.min_y } else { other.min_y },
    min_z: if self.min_z < other.min_z { self.min_z } else { other.min_z },
    max_x: if self.max_x > other.max_x { self.max_x } else { other.max_x },
    max_y: if self.max_y > other.max_y { self.max_y } else { other.max_y },
    max_z: if self.max_z > other.max_z { self.max_z } else { other.max_z },
  }
}

pub fn Box3::enlargement(self : Box3, other : Box3) -> Double {
  self.union(other).volume() - self.volume()
}

pub fn Box3::intersects(self : Box3, other : Box3) -> Bool {
  self.min_x <= other.max_x &&
  self.max_x >= other.min_x &&
  self.min_y <= other.max_y &&
  self.max_y >= other.min_y &&
  self.min_z <= other.max_z &&
  self.max_z >= other.min_z
}

pub fn Box3::min_dist_sq(
  self : Box3,
  px : Double,
  py : Double,
  pz : Double,
) -> Double {
  let dx = if px < self.min_x {
    self.min_x - px
  } else if px > self.max_x {
    px - self.max_x
  } else {
    0.0
  }
  let dy = if py < self.min_y {
    self.min_y - py
  } else if py > self.max_y {
    py - self.max_y
  } else {
    0.0
  }
  let dz = if pz < self.min_z {
    self.min_z - pz
  } else if pz > self.max_z {
    pz - self.max_z
  } else {
    0.0
  }
  dx * dx + dy * dy + dz * dz
}
