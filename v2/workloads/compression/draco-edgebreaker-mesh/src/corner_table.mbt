/// Corner-table half-edge mesh representation for 2-manifold triangle meshes.

pub struct QuantVert {
  x : Int
  y : Int
  z : Int
}

pub struct CornerTable {
  num_verts : Int
  num_tris : Int
  positions : Array[QuantVert]
  v_table : FixedArray[Int] // V[corner] -> vertex index
  o_table : FixedArray[Int] // O[corner] -> opposite corner (-1 if boundary)
}

pub fn tri_of(c : Int) -> Int {
  c / 3
}

pub fn next_c(c : Int) -> Int {
  let t = c / 3
  let r = c - t * 3
  if r == 2 {
    t * 3
  } else {
    c + 1
  }
}

pub fn prev_c(c : Int) -> Int {
  let t = c / 3
  let r = c - t * 3
  if r == 0 {
    t * 3 + 2
  } else {
    c - 1
  }
}

/// Build opposite-corner O[] table via open-addressing half-edge hash table.
pub fn CornerTable::from_triangles(
  positions : Array[QuantVert],
  tris : Array[Int],
) -> CornerTable {
  let num_verts = positions.length()
  let num_corners = tris.length()
  let num_tris = num_corners / 3
  let v_table = FixedArray::make(num_corners, 0)
  for c = 0; c < num_corners; c = c + 1 {
    v_table[c] = tris[c]
  }
  let o_table = FixedArray::make(num_corners, -1)

  // Open-addressing hash table mapping directed half-edge (u, v) -> corner
  let mut cap = 16
  while cap < num_corners * 2 {
    cap = cap << 1
  }
  let mask = cap - 1
  let keys = FixedArray::make(cap, 0UL)
  let vals = FixedArray::make(cap, -1)

  for c = 0; c < num_corners; c = c + 1 {
    let u = v_table[next_c(c)]
    let v = v_table[prev_c(c)]
    let key = (u.to_uint64() << 32) | v.to_uint64()
    let mut h = ((key ^ (key >> 30)) * 0xBF58476D1CE4E5B9UL).to_int() & mask
    while vals[h] >= 0 {
      h = (h + 1) & mask
    }
    keys[h] = key
    vals[h] = c
  }

  for c = 0; c < num_corners; c = c + 1 {
    let u = v_table[next_c(c)]
    let v = v_table[prev_c(c)]
    // Match twin half-edge (v, u)
    let rev_key = (v.to_uint64() << 32) | u.to_uint64()
    let mut h = ((rev_key ^ (rev_key >> 30)) * 0xBF58476D1CE4E5B9UL).to_int() &
      mask
    while vals[h] >= 0 {
      if keys[h] == rev_key {
        o_table[c] = vals[h]
        break
      }
      h = (h + 1) & mask
    }
  }

  { num_verts, num_tris, positions, v_table, o_table }
}

/// Verify closed 2-manifold invariants: O[O[c]] == c and Euler V - E + F == 2.
pub fn CornerTable::verify_manifold(self : CornerTable) -> Bool {
  let nc = self.num_tris * 3
  for c = 0; c < nc; c = c + 1 {
    let opp = self.o_table[c]
    if opp < 0 || opp >= nc {
      return false
    }
    if self.o_table[opp] != c {
      return false
    }
    let u0 = self.v_table[next_c(c)]
    let v0 = self.v_table[prev_c(c)]
    let u1 = self.v_table[next_c(opp)]
    let v1 = self.v_table[prev_c(opp)]
    if u0 != v1 || v0 != u1 {
      return false
    }
  }
  let edges = nc / 2
  let euler = self.num_verts - edges + self.num_tris
  euler == 2
}
