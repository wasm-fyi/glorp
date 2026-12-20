pub struct CsrGraph {
  num_v : Int
  num_e : Int
  offsets : FixedArray[Int]
  dst : FixedArray[Int]
  weight : FixedArray[Int]
}

priv struct EdgeTmp {
  u : Int
  v : Int
  w : Int
}

pub fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn build_csr(num_v : Int, edges : Array[EdgeTmp]) -> CsrGraph {
  let num_e = edges.length()
  let deg = FixedArray::make(num_v, 0)
  for i = 0; i < num_e; i = i + 1 {
    let e = edges[i]
    deg[e.u] = deg[e.u] + 1
  }
  let offsets = FixedArray::make(num_v + 1, 0)
  let cursor = FixedArray::make(num_v, 0)
  let mut sum = 0
  for i = 0; i < num_v; i = i + 1 {
    offsets[i] = sum
    cursor[i] = sum
    sum = sum + deg[i]
  }
  offsets[num_v] = sum

  let dst = FixedArray::make(num_e, 0)
  let weight = FixedArray::make(num_e, 0)
  for i = 0; i < num_e; i = i + 1 {
    let e = edges[i]
    let pos = cursor[e.u]
    cursor[e.u] = pos + 1
    dst[pos] = e.v
    weight[pos] = e.w
  }
  { num_v, num_e, offsets, dst, weight }
}

pub fn gen_grid_corridor(rows : Int, cols : Int, seed_in : UInt64) -> CsrGraph {
  let num_v = rows * cols
  let edges : Array[EdgeTmp] = []
  let mut rng = seed_in

  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      let u = r * cols + c
      if c + 1 < cols {
        rng = splitmix64(rng)
        let w1 = 10 + (rng % 35UL).to_int()
        edges.push({ u, v: u + 1, w: w1 })
        rng = splitmix64(rng)
        let w2 = 12 + (rng % 35UL).to_int()
        edges.push({ u: u + 1, v: u, w: w2 })
      }
      if r + 1 < rows {
        rng = splitmix64(rng)
        let w1 = 10 + (rng % 35UL).to_int()
        edges.push({ u, v: u + cols, w: w1 })
        rng = splitmix64(rng)
        let w2 = 12 + (rng % 35UL).to_int()
        edges.push({ u: u + cols, v: u, w: w2 })
      }
      if r + 1 < rows && c + 1 < cols {
        rng = splitmix64(rng)
        if (rng % 3UL) == 0UL {
          let wd = 16 + (rng % 40UL).to_int()
          edges.push({ u, v: u + cols + 1, w: wd })
        }
      }
      if r + 1 < rows && c > 0 {
        rng = splitmix64(rng)
        if (rng % 4UL) == 0UL {
          let wd = 18 + (rng % 40UL).to_int()
          edges.push({ u, v: u + cols - 1, w: wd })
        }
      }
    }
  }
  build_csr(num_v, edges)
}

pub fn gen_layered_transit(layers : Int, width : Int, seed_in : UInt64) -> CsrGraph {
  let num_v = layers * width + 2
  let src = 0
  let dst = num_v - 1
  let edges : Array[EdgeTmp] = []
  let mut rng = seed_in

  for j = 0; j < width; j = j + 1 {
    rng = splitmix64(rng)
    edges.push({ u: src, v: 1 + j, w: 5 + (rng % 20UL).to_int() })
    rng = splitmix64(rng)
    edges.push({ u: 1 + (layers - 1) * width + j, v: dst, w: 5 + (rng % 20UL).to_int() })
  }

  for l = 0; l < layers; l = l + 1 {
    let base = 1 + l * width
    // Lateral links within layer
    for j = 0; j < width; j = j + 1 {
      let u = base + j
      let nxt = base + ((j + 1) % width)
      rng = splitmix64(rng)
      edges.push({ u, v: nxt, w: 8 + (rng % 16UL).to_int() })
      if l + 1 < layers {
        let nbase = 1 + (l + 1) * width
        for off = 0; off < 3; off = off + 1 {
          let v = nbase + ((j + off) % width)
          rng = splitmix64(rng)
          edges.push({ u, v, w: 12 + (rng % 45UL).to_int() })
        }
      }
    }
    // Skip-layer express edges
    if l + 2 < layers {
      let sbase = 1 + (l + 2) * width
      for j = 0; j < width; j = j + 2 {
        rng = splitmix64(rng)
        edges.push({ u: base + j, v: sbase + ((j + 1) % width), w: 28 + (rng % 35UL).to_int() })
      }
    }
  }

  build_csr(num_v, edges)
}
