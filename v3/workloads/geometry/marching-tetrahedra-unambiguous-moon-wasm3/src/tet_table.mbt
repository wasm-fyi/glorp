// 6 positively-oriented Kuhn tetrahedra partitioning a unit cube [0,1]^3
// Corner index bit encoding: c = x | (y << 1) | (z << 2)
pub let kuhn_tets : FixedArray[FixedArray[Int]] = [
  [0, 1, 3, 7],
  [0, 5, 1, 7],
  [0, 3, 2, 7],
  [0, 2, 6, 7],
  [0, 4, 5, 7],
  [0, 6, 4, 7],
]

// 6 local edges of a tetrahedron (0..3)
pub let tet_edges : FixedArray[FixedArray[Int]] = [
  [0, 1],
  [0, 2],
  [0, 3],
  [1, 2],
  [1, 3],
  [2, 3],
]

// 16-case tetrahedron triangle lookup table (up to 2 triangles = 6 edge indices, -1 terminated)
pub let tet_tri_table : FixedArray[FixedArray[Int]] = [
  [-1, -1, -1, -1, -1, -1], // 0
  [0, 1, 2, -1, -1, -1],    // 1
  [0, 4, 3, -1, -1, -1],    // 2
  [1, 2, 4, 1, 4, 3],       // 3
  [1, 3, 5, -1, -1, -1],    // 4
  [0, 3, 5, 0, 5, 2],       // 5
  [0, 4, 5, 0, 5, 1],       // 6
  [2, 4, 5, -1, -1, -1],    // 7
  [2, 5, 4, -1, -1, -1],    // 8
  [0, 1, 5, 0, 5, 4],       // 9
  [0, 2, 5, 0, 5, 3],       // 10
  [1, 5, 3, -1, -1, -1],    // 11
  [1, 3, 4, 1, 4, 2],       // 12
  [0, 3, 4, -1, -1, -1],    // 13
  [0, 2, 1, -1, -1, -1],    // 14
  [-1, -1, -1, -1, -1, -1], // 15
]
