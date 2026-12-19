// ============================================================================
// Deterministic 2D Point Corpus & Range Query Verification Workload
// ============================================================================

fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn run_range_tree_workload() -> UInt64 {
  let num_points = 2048
  let num_queries = 256
  let coord_max = 100000

  let pts : Array[Point2D] = []
  let mut rng = 0x4348415A454C4C45UL

  for i = 0; i < num_points; i = i + 1 {
    rng = splitmix64(rng)
    let r1 = rng
    rng = splitmix64(rng)
    let r2 = rng

    // Mix clustered bands, grid-aligned duplicates, and uniform points
    let x = if i % 11 == 0 {
      ((i * 173) % 50) * 2000
    } else {
      (r1 % coord_max.to_uint64()).to_int()
    }
    let y = if i % 13 == 0 {
      ((i * 211) % 40) * 2500
    } else {
      (r2 % coord_max.to_uint64()).to_int()
    }
    let w = ((r1 >> 20) ^ (r2 >> 16)) % 10000UL + 1UL
    pts.push(Point2D::{ x, y, id: i, weight: w })
  }

  let sorted_pts = sort_points_by_x(pts)
  let node_cnt = FixedArray::make(1, 0)
  let cascade_cnt = FixedArray::make(1, 0)
  let tree = build_node(sorted_pts, 0, sorted_pts.length(), node_cnt, cascade_cnt)

  let mut h = 14695981039346656037UL
  h = fnv_mix(h, node_cnt[0].to_uint64())
  h = fnv_mix(h, cascade_cnt[0].to_uint64())

  // Exercise Wasm 3.0 exception handling on malformed query boxes
  let mut bad_caught = 0
  for k = 0; k < 8; k = k + 1 {
    let x1 = 50000 + k * 100
    let x2 = x1 - 50 - k
    let res : Result[QueryResult, RangeQueryError] = try {
      Ok(query_rect(tree, pts, x1, x2, 1000, 2000))
    } catch {
      e => Err(e)
    }
    match res {
      Err(InvalidBounds(bx1, bx2, _, _)) => {
        bad_caught = bad_caught + 1
        h = fnv_mix(h, (bx1 - bx2).to_uint64())
      }
      Ok(_) => ()
    }
  }
  h = fnv_mix(h, bad_caught.to_uint64())

  // Run 256 orthogonal 2D rectangle queries across multiple aspect ratios
  let mut total_reported = 0UL
  let mut total_visited = 0UL
  let mut mismatches = 0UL

  for q = 0; q < num_queries; q = q + 1 {
    rng = splitmix64(rng)
    let r1 = rng
    rng = splitmix64(rng)
    let r2 = rng

    let x1 = (r1 % 85000UL).to_int()
    let y1 = (r2 % 85000UL).to_int()
    let (dx, dy) = match q % 4 {
      0 => ((r1 >> 20) % 12000UL + 500UL, (r2 >> 20) % 12000UL + 500UL)
      1 => ((r1 >> 20) % 30000UL + 2000UL, (r2 >> 20) % 2500UL + 200UL)
      2 => ((r1 >> 20) % 2500UL + 200UL, (r2 >> 20) % 30000UL + 2000UL)
      _ => ((r1 >> 20) % 6000UL + 100UL, (r2 >> 20) % 6000UL + 100UL)
    }
    let x2 = x1 + dx.to_int()
    let y2 = y1 + dy.to_int()

    let qres : Result[QueryResult, RangeQueryError] = try {
      Ok(query_rect(tree, pts, x1, x2, y1, y2))
    } catch {
      e => Err(e)
    }
    match qres {
      Ok(res) => {
        total_reported = total_reported + res.count.to_uint64()
        total_visited = total_visited + res.nodes_visited.to_uint64()
        h = fnv_mix(h, (res.count.to_uint64() << 32) ^ res.xor_hash)
        h = fnv_mix(h, res.weight_sum)

        if q % 8 == 0 {
          let (bf_cnt, bf_xh, bf_w) = brute_force_rect(pts, x1, x2, y1, y2)
          if bf_cnt != res.count || bf_xh != res.xor_hash || bf_w != res.weight_sum {
            mismatches = mismatches + 1UL
          }
        }
      }
      Err(_) => mismatches = mismatches + 1UL
    }
  }

  h = fnv_mix(h, total_reported)
  h = fnv_mix(h, total_visited)
  h = fnv_mix(h, mismatches)
  h ^ (mismatches << 56)
}
