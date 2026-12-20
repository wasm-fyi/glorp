const TABLE_SIZE : Int = 4096
const TABLE_MASK : Int = 4095
const EMPTY_KEY : UInt64 = 0xFFFFFFFFFFFFFFFFUL

priv struct SpatialHashGrid {
  cell_keys : FixedArray[UInt64]
  cell_head : FixedArray[Int]
  next_particle : FixedArray[Int]
  inv_cell : Double
}

fn SpatialHashGrid::new(num_particles : Int, cell_size : Double) -> SpatialHashGrid {
  {
    cell_keys: FixedArray::make(TABLE_SIZE, EMPTY_KEY),
    cell_head: FixedArray::make(TABLE_SIZE, -1),
    next_particle: FixedArray::make(num_particles, -1),
    inv_cell: 1.0 / cell_size,
  }
}

fn SpatialHashGrid::clear(self : SpatialHashGrid) -> Unit {
  self.cell_keys.fill(EMPTY_KEY)
  self.cell_head.fill(-1)
  self.next_particle.fill(-1)
}

fn SpatialHashGrid::insert(self : SpatialHashGrid, pid : Int, x : Double, y : Double, z : Double) -> Unit {
  let ix = floor_cell(x, self.inv_cell)
  let iy = floor_cell(y, self.inv_cell)
  let iz = floor_cell(z, self.inv_cell)
  let key = morton3d(ix, iy, iz)
  let mut slot = hash_morton_slot(key, TABLE_MASK)
  for _probe = 0; _probe < TABLE_SIZE; _probe = _probe + 1 {
    let k = self.cell_keys[slot]
    if k == EMPTY_KEY {
      self.cell_keys[slot] = key
      self.next_particle[pid] = -1
      self.cell_head[slot] = pid
      return
    }
    if k == key {
      self.next_particle[pid] = self.cell_head[slot]
      self.cell_head[slot] = pid
      return
    }
    slot = (slot + 1) & TABLE_MASK
  }
}

fn SpatialHashGrid::find_slot(self : SpatialHashGrid, key : UInt64) -> Int {
  let mut slot = hash_morton_slot(key, TABLE_MASK)
  for _probe = 0; _probe < TABLE_SIZE; _probe = _probe + 1 {
    let k = self.cell_keys[slot]
    if k == key {
      return slot
    }
    if k == EMPTY_KEY {
      return -1
    }
    slot = (slot + 1) & TABLE_MASK
  }
  -1
}

priv struct QueryAcc {
  count : Int
  density : Double
  fx : Double
  fy : Double
  fz : Double
}

fn SpatialHashGrid::query_radius(
  self : SpatialHashGrid,
  pid : Int,
  px : FixedArray[Double],
  py : FixedArray[Double],
  pz : FixedArray[Double],
  radius : Double
) -> QueryAcc {
  let qx = px[pid]
  let qy = py[pid]
  let qz = pz[pid]
  let r2 = radius * radius
  let cx = floor_cell(qx, self.inv_cell)
  let cy = floor_cell(qy, self.inv_cell)
  let cz = floor_cell(qz, self.inv_cell)

  let mut count = 0
  let mut density = 0.0
  let mut fx = 0.0
  let mut fy = 0.0
  let mut fz = 0.0

  for dz = -1; dz <= 1; dz = dz + 1 {
    for dy = -1; dy <= 1; dy = dy + 1 {
      for dx = -1; dx <= 1; dx = dx + 1 {
        let key = morton3d(cx + dx, cy + dy, cz + dz)
        let slot = self.find_slot(key)
        if slot >= 0 {
          let mut j = self.cell_head[slot]
          while j >= 0 {
            if j != pid {
              let ddx = qx - px[j]
              let ddy = qy - py[j]
              let ddz = qz - pz[j]
              let dist2 = ddx * ddx + ddy * ddy + ddz * ddz
              if dist2 <= r2 {
                count = count + 1
                let w = 1.0 - dist2 / r2
                density = density + w * w * w
                let rep = w * w
                fx = fx + ddx * rep
                fy = fy + ddy * rep
                fz = fz + ddz * rep
              }
            }
            j = self.next_particle[j]
          }
        }
      }
    }
  }

  { count, density, fx, fy, fz }
}
