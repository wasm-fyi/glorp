// GC Union-Find Component Graph & Boundary Edge Clustering

pub struct UnionFind {
  parent : Array[Int]
  size : Array[Int]
}

pub fn UnionFind::new(n : Int) -> UnionFind {
  let parent = Array::make(n, 0)
  let size = Array::make(n, 1)
  for i = 0; i < n; i = i + 1 {
    parent[i] = i
  }
  { parent, size }
}

pub fn UnionFind::find(self : UnionFind, x_in : Int) -> Int {
  let mut x = x_in
  while self.parent[x] != x {
    let p = self.parent[x]
    self.parent[x] = self.parent[p]
    x = p
  }
  x
}

pub fn UnionFind::union_ids(self : UnionFind, a : Int, b : Int) -> Int {
  let ra = self.find(a)
  let rb = self.find(b)
  if ra == rb {
    return ra
  }
  if self.size[ra] < self.size[rb] {
    self.parent[ra] = rb
    self.size[rb] = self.size[rb] + self.size[ra]
    rb
  } else {
    self.parent[rb] = ra
    self.size[ra] = self.size[ra] + self.size[rb]
    ra
  }
}

pub struct EdgePt {
  x : Double      // half-pixel shifted boundary x
  y : Double      // half-pixel shifted boundary y
  gx : Double     // signed x gradient (white - black)
  gy : Double     // signed y gradient (white - black)
  mut theta : Double
}

pub struct EdgeCluster {
  key : UInt64
  pts : Array[EdgePt]
}

pub struct ClusterTable {
  cap : Int
  keys : Array[UInt64]
  occupied : Array[Bool]
  clusters : Array[EdgeCluster]
}

pub fn ClusterTable::new(cap : Int) -> ClusterTable {
  let keys = Array::make(cap, 0UL)
  let occupied = Array::make(cap, false)
  let empty_cluster : EdgeCluster = { key: 0UL, pts: [] }
  let clusters = Array::make(cap, empty_cluster)
  { cap, keys, occupied, clusters }
}

pub fn ClusterTable::add_point(self : ClusterTable, rep_a : Int, rep_b : Int, pt : EdgePt) -> Unit {
  let lo = if rep_a < rep_b { rep_a } else { rep_b }
  let hi = if rep_a < rep_b { rep_b } else { rep_a }
  let key = (lo.to_uint64() << 32) | hi.to_uint64()
  let mask = self.cap - 1
  let mut slot = ((key * 0x9e3779b97f4a7c15UL) >> 48).to_int() & mask
  for _probe = 0; _probe < self.cap; _probe = _probe + 1 {
    if !self.occupied[slot] {
      self.occupied[slot] = true
      self.keys[slot] = key
      self.clusters[slot] = { key, pts: [pt] }
      return
    }
    if self.keys[slot] == key {
      self.clusters[slot].pts.push(pt)
      return
    }
    slot = (slot + 1) & mask
  }
}

pub fn ClusterTable::collect_valid(self : ClusterTable, min_pts : Int) -> Array[EdgeCluster] {
  let out : Array[EdgeCluster] = []
  for i = 0; i < self.cap; i = i + 1 {
    if self.occupied[i] && self.clusters[i].pts.length() >= min_pts {
      out.push(self.clusters[i])
    }
  }
  out
}
