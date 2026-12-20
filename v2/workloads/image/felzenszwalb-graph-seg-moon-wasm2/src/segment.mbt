// ============================================================================
// Felzenszwalb-Huttenlocher MST Graph Segmentation + Region Adjacency Stats
// ============================================================================

priv struct GraphEdge {
  u : Int
  v : Int
  w : Double
}

priv struct SegSummary {
  num_regions : Int
  boundary_pixels : Int
  rag_edges : Int
  largest_region : Int
  region_hash : UInt64
  label_hash : UInt64
}

fn color_dist(img : RgbImage, u : Int, v : Int) -> Double {
  let dr = img.r[u] - img.r[v]
  let dg = img.g[u] - img.g[v]
  let db = img.b[u] - img.b[v]
  (dr * dr + dg * dg + db * db).sqrt()
}

fn build_8conn_edges(img : RgbImage) -> Array[GraphEdge] {
  let w = img.width
  let h = img.height
  let edges : Array[GraphEdge] = Array(capacity=w * h * 4)

  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let u = y * w + x
      if x + 1 < w {
        let v = u + 1
        edges.push({ u, v, w: color_dist(img, u, v) })
      }
      if y + 1 < h {
        let v = (y + 1) * w + x
        edges.push({ u, v, w: color_dist(img, u, v) })
      }
      if x + 1 < w && y + 1 < h {
        let v = (y + 1) * w + (x + 1)
        edges.push({ u, v, w: color_dist(img, u, v) })
      }
      if x + 1 < w && y > 0 {
        let v = (y - 1) * w + (x + 1)
        edges.push({ u, v, w: color_dist(img, u, v) })
      }
    }
  }

  edges.sort_by(fn(a, b) {
    if a.w < b.w {
      -1
    } else if a.w > b.w {
      1
    } else if a.u != b.u {
      a.u - b.u
    } else {
      a.v - b.v
    }
  })

  edges
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn run_felzenszwalb(
  img : RgbImage,
  k_thresh : Double,
  min_size : Int,
) -> SegSummary {
  let smoothed = smooth_rgb(img)
  let edges = build_8conn_edges(smoothed)
  let uf = DisjointSet::from_image(smoothed)

  // Phase 1: Kruskal MST merging with Felzenszwalb adaptive threshold
  for i = 0; i < edges.length(); i = i + 1 {
    let e = edges[i]
    let a = uf.find(e.u)
    let b = uf.find(e.v)
    if a != b {
      let ca = uf.comps[a]
      let cb = uf.comps[b]
      let ta = ca.int_diff + k_thresh / ca.size.to_double()
      let tb = cb.int_diff + k_thresh / cb.size.to_double()
      let m = if ta < tb { ta } else { tb }
      if e.w <= m {
        ignore(uf.join(a, b, e.w))
      }
    }
  }

  // Phase 2: Enforce minimum component size along lightest inter-region edges
  for i = 0; i < edges.length(); i = i + 1 {
    let e = edges[i]
    let a = uf.find(e.u)
    let b = uf.find(e.v)
    if a != b && (uf.comps[a].size < min_size || uf.comps[b].size < min_size) {
      ignore(uf.join(a, b, e.w))
    }
  }

  // Phase 3: Canonicalize component IDs in scanline order & build Region Adjacency Graph
  let w = img.width
  let h = img.height
  let n = w * h
  let root_to_cid : @hashmap.HashMap[Int, Int] = @hashmap.HashMap([], capacity=256)
  let cid_list : Array[Component] = []
  let labels = Array::make(n, 0)

  let mut next_cid = 0
  let mut largest = 0
  let mut label_h = 14695981039346656037UL

  for i = 0; i < n; i = i + 1 {
    let r = uf.find(i)
    let cid = match root_to_cid.get(r) {
      Some(id) => id
      None => {
        let id = next_cid
        next_cid = next_cid + 1
        root_to_cid.set(r, id)
        let comp = uf.comps[r]
        cid_list.push(comp)
        if comp.size > largest {
          largest = comp.size
        }
        id
      }
    }
    labels[i] = cid
    label_h = fnv_mix(label_h, cid.to_uint64())
  }

  // Count boundary pixels & unique Region Adjacency Graph (RAG) edges
  let rag_seen : @hashmap.HashMap[UInt64, Bool] = @hashmap.HashMap([], capacity=512)
  let mut boundary_px = 0

  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let idx = y * w + x
      let c0 = labels[idx]
      let mut is_bnd = false
      if x + 1 < w {
        let c1 = labels[idx + 1]
        if c0 != c1 {
          is_bnd = true
          let lo = if c0 < c1 { c0 } else { c1 }
          let hi = if c0 < c1 { c1 } else { c0 }
          let key = (lo.to_uint64() << 32) | hi.to_uint64()
          rag_seen.set(key, true)
        }
      }
      if y + 1 < h {
        let c2 = labels[idx + w]
        if c0 != c2 {
          is_bnd = true
          let lo = if c0 < c2 { c0 } else { c2 }
          let hi = if c0 < c2 { c2 } else { c0 }
          let key = (lo.to_uint64() << 32) | hi.to_uint64()
          rag_seen.set(key, true)
        }
      }
      if is_bnd {
        boundary_px = boundary_px + 1
      }
    }
  }

  let mut reg_h = 14695981039346656037UL
  for c = 0; c < cid_list.length(); c = c + 1 {
    let comp = cid_list[c]
    let inv_s = 1.0 / comp.size.to_double()
    let mr = (comp.sum_r * inv_s + 0.5).to_int()
    let mg = (comp.sum_g * inv_s + 0.5).to_int()
    let mb = (comp.sum_b * inv_s + 0.5).to_int()
    reg_h = fnv_mix(reg_h, comp.size.to_uint64())
    reg_h = fnv_mix(reg_h, ((mr << 16) | (mg << 8) | mb).to_uint64())
    reg_h = fnv_mix(reg_h, ((comp.min_x << 24) | (comp.max_x << 16) | (comp.min_y << 8) | comp.max_y).to_uint64())
  }

  {
    num_regions: next_cid,
    boundary_pixels: boundary_px,
    rag_edges: rag_seen.length(),
    largest_region: largest,
    region_hash: reg_h,
    label_hash: label_h,
  }
}
