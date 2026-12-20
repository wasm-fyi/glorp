/// Simulates a k-entry FIFO post-transform vertex cache and returns (misses, ACMR).
fn compute_acmr(indices : FixedArray[Int], num_tris : Int, cache_size : Int) -> (Int, Double) {
  let cache = FixedArray::make(cache_size, -1)
  let mut head = 0
  let mut misses = 0
  let total = num_tris * 3
  for i = 0; i < total; i = i + 1 {
    let v = indices[i]
    let mut hit = false
    for c = 0; c < cache_size; c = c + 1 {
      if cache[c] == v {
        hit = true
        break
      }
    }
    if !hit {
      misses = misses + 1
      cache[head] = v
      head = head + 1
      if head == cache_size {
        head = 0
      }
    }
  }
  (misses, misses.to_double() / num_tris.to_double())
}

fn skip_dead_end(
  live_tris : FixedArray[Int],
  dead_stack : Array[Int],
  cursor : Ref[Int],
  num_verts : Int
) -> Int {
  while dead_stack.length() > 0 {
    let d = dead_stack.unsafe_pop()
    if live_tris[d] > 0 {
      return d
    }
  }
  while cursor.val < num_verts {
    let c = cursor.val
    cursor.val = c + 1
    if live_tris[c] > 0 {
      return c
    }
  }
  -1
}

fn get_next_vertex(
  num_verts : Int,
  cache_size : Int,
  s : Int,
  candidates : Array[Int],
  cache_ts : FixedArray[Int],
  live_tris : FixedArray[Int],
  dead_stack : Array[Int],
  cursor : Ref[Int]
) -> Int {
  let mut best_v = -1
  let mut best_p = -1
  for i = 0; i < candidates.length(); i = i + 1 {
    let v = candidates[i]
    let lt = live_tris[v]
    if lt > 0 {
      let age = s - cache_ts[v]
      let p = if age + 2 * lt <= cache_size { age } else { 0 }
      if p > best_p {
        best_p = p
        best_v = v
      }
    }
  }
  if best_v == -1 {
    skip_dead_end(live_tris, dead_stack, cursor, num_verts)
  } else {
    best_v
  }
}

/// Sander et al. (2007) Tipsify linear-time vertex cache reordering using CSR adjacency
/// and a dead-end vertex stack.
fn tipsify_reorder(mesh : TriMesh, cache_size : Int) -> FixedArray[Int] {
  let nv = mesh.num_verts
  let nt = mesh.num_tris
  let src = mesh.indices

  // 1. Build CSR vertex-to-triangle adjacency
  let live_tris = FixedArray::make(nv, 0)
  for i = 0; i < nt * 3; i = i + 1 {
    let v = src[i]
    live_tris[v] = live_tris[v] + 1
  }

  let offsets = FixedArray::make(nv + 1, 0)
  for v = 0; v < nv; v = v + 1 {
    offsets[v + 1] = offsets[v] + live_tris[v]
  }

  let write_pos = FixedArray::make(nv, 0)
  for v = 0; v < nv; v = v + 1 {
    write_pos[v] = offsets[v]
  }

  let adj = FixedArray::make(nt * 3, 0)
  for t = 0; t < nt; t = t + 1 {
    for k = 0; k < 3; k = k + 1 {
      let v = src[t * 3 + k]
      let pos = write_pos[v]
      adj[pos] = t
      write_pos[v] = pos + 1
    }
  }

  // 2. Initialize Tipsify state
  let cache_ts = FixedArray::make(nv, 0)
  let emitted = FixedArray::make(nt, false)
  let out = FixedArray::make(nt * 3, 0)
  let dead_stack : Array[Int] = []
  let candidates : Array[Int] = []
  let cursor : Ref[Int] = { val: 0 }

  let mut s = cache_size + 1
  let mut out_t = 0
  let mut f = 0
  while f < nv && live_tris[f] == 0 {
    f = f + 1
  }
  if f >= nv {
    return out
  }
  cursor.val = f + 1

  while f >= 0 {
    candidates.clear()
    let start = offsets[f]
    let end = offsets[f + 1]
    for p = start; p < end; p = p + 1 {
      let t = adj[p]
      if !emitted[t] {
        emitted[t] = true
        for k = 0; k < 3; k = k + 1 {
          let v = src[t * 3 + k]
          out[out_t * 3 + k] = v
          dead_stack.push(v)
          candidates.push(v)
          live_tris[v] = live_tris[v] - 1
          if (s - cache_ts[v]) > cache_size {
            cache_ts[v] = s
            s = s + 1
          }
        }
        out_t = out_t + 1
      }
    }
    f = get_next_vertex(
      nv, cache_size, s, candidates, cache_ts, live_tris, dead_stack, cursor,
    )
  }

  out
}
