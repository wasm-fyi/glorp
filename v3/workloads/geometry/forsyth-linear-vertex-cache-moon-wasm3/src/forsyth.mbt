// Tom Forsyth "Linear-Speed Vertex Cache Optimisation" (2006)
// Uses a 32-entry LRU ring score table, valence boost table, CSR vertex->triangle adjacency,
// and incremental neighbor score propagation.

const CACHE_SIZE : Int = 32
const CACHE_RING_SLOTS : Int = 35 // 32 active + up to 3 evicted vertices per triangle
const MAX_VALENCE_TABLE : Int = 64

pub struct ForsythTables {
  cache_scores : FixedArray[Double]
  valence_scores : FixedArray[Double]
}

pub fn build_forsyth_tables() -> ForsythTables {
  let cache_scores = FixedArray::make(CACHE_SIZE, 0.0)
  for pos = 0; pos < CACHE_SIZE; pos = pos + 1 {
    if pos < 3 {
      cache_scores[pos] = 0.75
    } else {
      let scale = 1.0 / (CACHE_SIZE - 3).to_double()
      let s = 1.0 - (pos - 3).to_double() * scale
      // CacheDecayPower = 1.5 => s^(1.5) = s * sqrt(s)
      cache_scores[pos] = s * s.sqrt()
    }
  }
  let valence_scores = FixedArray::make(MAX_VALENCE_TABLE, 0.0)
  for val = 1; val < MAX_VALENCE_TABLE; val = val + 1 {
    // ValenceBoostScale * val^(-0.5)
    valence_scores[val] = 2.0 / val.to_double().sqrt()
  }
  { cache_scores, valence_scores }
}

fn compute_vertex_score(
  tables : ForsythTables,
  cache_pos : Int,
  active_tris : Int,
) -> Double {
  if active_tris <= 0 {
    return -1.0
  }
  let mut score = if cache_pos >= 0 && cache_pos < CACHE_SIZE {
    tables.cache_scores[cache_pos]
  } else {
    0.0
  }
  if active_tris < MAX_VALENCE_TABLE {
    score = score + tables.valence_scores[active_tris]
  } else {
    score = score + 2.0 / active_tris.to_double().sqrt()
  }
  score
}

pub fn forsyth_optimize(
  indices : FixedArray[Int],
  num_verts : Int,
  num_tris : Int,
  tables : ForsythTables,
) -> FixedArray[Int] {
  let out = FixedArray::make(num_tris * 3, 0)
  if num_tris == 0 || num_verts == 0 {
    return out
  }

  // 1. Per-vertex valence count & CSR offset build
  let v_active = FixedArray::make(num_verts, 0)
  for t = 0; t < num_tris; t = t + 1 {
    let i0 = indices[t * 3]
    let i1 = indices[t * 3 + 1]
    let i2 = indices[t * 3 + 2]
    v_active[i0] = v_active[i0] + 1
    v_active[i1] = v_active[i1] + 1
    v_active[i2] = v_active[i2] + 1
  }

  let v_offset = FixedArray::make(num_verts + 1, 0)
  for v = 0; v < num_verts; v = v + 1 {
    v_offset[v + 1] = v_offset[v] + v_active[v]
  }

  let total_adj = v_offset[num_verts]
  let adj_tris = FixedArray::make(total_adj, 0)
  let v_cursor = FixedArray::make(num_verts, 0)
  for v = 0; v < num_verts; v = v + 1 {
    v_cursor[v] = v_offset[v]
  }
  for t = 0; t < num_tris; t = t + 1 {
    let i0 = indices[t * 3]
    let i1 = indices[t * 3 + 1]
    let i2 = indices[t * 3 + 2]
    adj_tris[v_cursor[i0]] = t
    v_cursor[i0] = v_cursor[i0] + 1
    adj_tris[v_cursor[i1]] = t
    v_cursor[i1] = v_cursor[i1] + 1
    adj_tris[v_cursor[i2]] = t
    v_cursor[i2] = v_cursor[i2] + 1
  }

  // 2. Initialize vertex scores and triangle scores
  let v_cache_pos = FixedArray::make(num_verts, -1)
  let v_score = FixedArray::make(num_verts, 0.0)
  for v = 0; v < num_verts; v = v + 1 {
    v_score[v] = compute_vertex_score(tables, -1, v_active[v])
  }

  let tri_drawn = FixedArray::make(num_tris, false)
  let tri_score = FixedArray::make(num_tris, 0.0)
  let mut best_tri = 0
  let mut best_score = -1.0
  for t = 0; t < num_tris; t = t + 1 {
    let s = v_score[indices[t * 3]] +
      v_score[indices[t * 3 + 1]] +
      v_score[indices[t * 3 + 2]]
    tri_score[t] = s
    if s > best_score {
      best_score = s
      best_tri = t
    }
  }

  // 3. Linear-time LRU vertex cache loop
  let lru = FixedArray::make(CACHE_RING_SLOTS, -1)
  let mut lru_len = 0
  let mut out_count = 0
  let mut scan_cursor = 0

  while out_count < num_tris {
    if best_tri < 0 {
      // Disconnected component fallback: pick highest-scoring remaining triangle in a bounded scan
      // or first undrawn if component is isolated.
      let mut fallback_tri = -1
      let mut fallback_score = -1.0
      while scan_cursor < num_tris {
        if !tri_drawn[scan_cursor] {
          fallback_tri = scan_cursor
          fallback_score = tri_score[scan_cursor]
          break
        }
        scan_cursor = scan_cursor + 1
      }
      if fallback_tri < 0 {
        break
      }
      // Look ahead up to 16 triangles for an even better seed
      let limit = if scan_cursor + 16 < num_tris { scan_cursor + 16 } else { num_tris }
      for k = scan_cursor + 1; k < limit; k = k + 1 {
        if !tri_drawn[k] && tri_score[k] > fallback_score {
          fallback_score = tri_score[k]
          fallback_tri = k
        }
      }
      best_tri = fallback_tri
    }

    let tri = best_tri
    tri_drawn[tri] = true

    let a = indices[tri * 3]
    let b = indices[tri * 3 + 1]
    let c = indices[tri * 3 + 2]
    out[out_count * 3] = a
    out[out_count * 3 + 1] = b
    out[out_count * 3 + 2] = c
    out_count = out_count + 1

    // Decrement active valences
    v_active[a] = v_active[a] - 1
    v_active[b] = v_active[b] - 1
    v_active[c] = v_active[c] - 1

    // Move a, b, c to the front of the LRU cache
    let tri_verts : FixedArray[Int] = [a, b, c]
    for vi = 0; vi < 3; vi = vi + 1 {
      let v = tri_verts[vi]
      let old_pos = v_cache_pos[v]
      if old_pos >= 0 {
        // Shift entries [0 .. old_pos-1] right by 1
        let mut p = old_pos
        while p > 0 {
          let moved = lru[p - 1]
          lru[p] = moved
          v_cache_pos[moved] = p
          p = p - 1
        }
        lru[0] = v
        v_cache_pos[v] = 0
      } else {
        // Insert at 0, shifting existing up to CACHE_RING_SLOTS - 1
        let cap = if lru_len < CACHE_RING_SLOTS - 1 {
          lru_len
        } else {
          CACHE_RING_SLOTS - 1
        }
        let mut p = cap
        while p > 0 {
          let moved = lru[p - 1]
          lru[p] = moved
          if moved >= 0 {
            v_cache_pos[moved] = p
          }
          p = p - 1
        }
        lru[0] = v
        v_cache_pos[v] = 0
        if lru_len < CACHE_RING_SLOTS {
          lru_len = lru_len + 1
        }
      }
    }

    // Recompute vertex scores for LRU entries and update adjacent triangle scores
    let mut next_best = -1
    let mut next_best_score = -1.0

    for p = 0; p < lru_len; p = p + 1 {
      let v = lru[p]
      if v < 0 {
        continue
      }
      if p >= CACHE_SIZE {
        v_cache_pos[v] = -1
      }
      let new_vs = compute_vertex_score(
        tables,
        if p < CACHE_SIZE { p } else { -1 },
        v_active[v],
      )
      let delta = new_vs - v_score[v]
      v_score[v] = new_vs

      let start = v_offset[v]
      let end = v_offset[v + 1]
      for k = start; k < end; k = k + 1 {
        let nb_tri = adj_tris[k]
        if !tri_drawn[nb_tri] {
          let ts = tri_score[nb_tri] + delta
          tri_score[nb_tri] = ts
          if ts > next_best_score {
            next_best_score = ts
            next_best = nb_tri
          }
        }
      }
    }

    if lru_len > CACHE_SIZE {
      for p = CACHE_SIZE; p < lru_len; p = p + 1 {
        lru[p] = -1
      }
      lru_len = CACHE_SIZE
    }

    best_tri = next_best
  }

  out
}

// Post-Forsyth linear vertex cache re-indexing (vertex fetch optimization)
pub fn optimize_vertex_fetch(
  indices : FixedArray[Int],
  num_verts : Int,
  num_tris : Int,
) -> (FixedArray[Int], Int) {
  let remap = FixedArray::make(num_verts, -1)
  let total_idx = num_tris * 3
  let out = FixedArray::make(total_idx, 0)
  let mut next_v = 0
  for i = 0; i < total_idx; i = i + 1 {
    let old_v = indices[i]
    let mapped = remap[old_v]
    if mapped < 0 {
      remap[old_v] = next_v
      out[i] = next_v
      next_v = next_v + 1
    } else {
      out[i] = mapped
    }
  }
  (out, next_v)
}
