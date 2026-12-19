// ============================================================================
// Rich Biconnected Graph Corpus (12 Families: S/P/Q/R, Planar & Non-Planar)
// ============================================================================

fn add_wheel(g : MultiGraph, hub : Int, rim : Array[Int]) -> Unit {
  let k = rim.length()
  for i = 0; i < k; i = i + 1 {
    g.add_edge(hub, rim[i])
    g.add_edge(rim[i], rim[(i + 1) % k])
  }
}

fn add_k4(g : MultiGraph, a : Int, b : Int, c : Int, d : Int) -> Unit {
  g.add_edge(a, b)
  g.add_edge(a, c)
  g.add_edge(a, d)
  g.add_edge(b, c)
  g.add_edge(b, d)
  g.add_edge(c, d)
}

fn add_prism(g : MultiGraph, top : Array[Int], bot : Array[Int]) -> Unit {
  let k = top.length()
  for i = 0; i < k; i = i + 1 {
    g.add_edge(top[i], top[(i + 1) % k])
    g.add_edge(bot[i], bot[(i + 1) % k])
    g.add_edge(top[i], bot[i])
  }
}

/// 1. Nested series-parallel diamond ladder (S & P nodes only, planar)
fn gen_nested_series_parallel() -> MultiGraph {
  let g = MultiGraph::new("nested_series_parallel", 26)
  // Parallel paths between (0, 1) with nested diamonds and multi-edges
  g.add_edge(0, 1)
  g.add_edge(0, 1) // 2 parallel base edges
  let mut cur_v = 2
  for branch = 0; branch < 4; branch = branch + 1 {
    let a = cur_v
    let b = cur_v + 1
    let c = cur_v + 2
    let d = cur_v + 3
    let e = cur_v + 4
    let f = cur_v + 5
    cur_v = cur_v + 6
    g.add_edge(0, a)
    g.add_edge(a, b)
    g.add_edge(b, e)
    g.add_edge(a, c)
    g.add_edge(c, d)
    g.add_edge(d, e)
    g.add_edge(a, e) // parallel shortcut across inner diamond
    g.add_edge(e, f)
    g.add_edge(f, 1)
    if branch % 2 == 0 {
      g.add_edge(e, 1)
    }
  }
  g
}

/// 2. Chain of Wheel graphs W_6, W_8, W_10 glued at separation pairs with multi-bonds
fn gen_wheel_bond_chain() -> MultiGraph {
  // W_6: 0..6 (hub 0, rim 1..6)
  // W_8: hub 7, shares rim edge (5, 6), new rim 8..13
  // W_10: hub 14, shares rim edge (12, 13), new rim 15..22
  // Plus series path 1 -> 23 -> 24 -> 15 and parallel bond on (5, 6)
  let g = MultiGraph::new("wheel_bond_chain", 25)
  add_wheel(g, 0, [1, 2, 3, 4, 5, 6])
  add_wheel(g, 7, [5, 6, 8, 9, 10, 11, 12, 13])
  add_wheel(g, 14, [12, 13, 15, 16, 17, 18, 19, 20, 21, 22])
  // Add parallel bond on (5, 6) and subdivided ear on (12, 13)
  g.add_edge(5, 6)
  g.add_edge(12, 23)
  g.add_edge(23, 24)
  g.add_edge(24, 13)
  g
}

/// 3. Prism + Cube + Octahedron + Antiprism glued into a deep SPQR tree
fn gen_polyhedra_spqr_tree() -> MultiGraph {
  let g = MultiGraph::new("polyhedra_spqr_tree", 30)
  // Triangular prism on 0..5
  add_prism(g, [0, 1, 2], [3, 4, 5])
  // Cube on {4, 5, 6, 7} x {8, 9, 10, 11} sharing edge (4, 5)
  add_prism(g, [4, 5, 6, 7], [8, 9, 10, 11])
  // Octahedron (6V, 12E) on {10, 11, 12, 13, 14, 15} sharing edge (10, 11)
  // Pairs of opposite vertices: (10,14), (11,15), (12,13)
  let oct = [10, 11, 12, 13, 14, 15]
  for i = 0; i < 6; i = i + 1 {
    for j = i + 1; j < 6; j = j + 1 {
      let opp = (i == 0 && j == 4) || (i == 1 && j == 5) || (i == 2 && j == 3)
      if !opp {
        g.add_edge(oct[i], oct[j])
      }
    }
  }
  // Pentagonal antiprism on top {14, 15, 16, 17, 18}, bot {19, 20, 21, 22, 23} sharing (14, 15)
  let ap_t = [14, 15, 16, 17, 18]
  let ap_b = [19, 20, 21, 22, 23]
  for i = 0; i < 5; i = i + 1 {
    g.add_edge(ap_t[i], ap_t[(i + 1) % 5])
    g.add_edge(ap_b[i], ap_b[(i + 1) % 5])
    g.add_edge(ap_t[i], ap_b[i])
    g.add_edge(ap_t[(i + 1) % 5], ap_b[i])
  }
  // Series-parallel bridge attached across (0, 3) with 6 extra vertices 24..29
  g.add_edge(0, 24)
  g.add_edge(24, 25)
  g.add_edge(25, 26)
  g.add_edge(26, 3)
  g.add_edge(24, 27)
  g.add_edge(27, 26)
  g.add_edge(0, 28)
  g.add_edge(28, 29)
  g.add_edge(29, 3)
  g
}

/// 4. Icosahedron (12V, 30E maximal planar R-node) + subdivided ears + 4-bond
fn gen_icosahedron_augmented() -> MultiGraph {
  let g = MultiGraph::new("icosahedron_augmented", 20)
  // North pole 0, upper ring 1..5, lower ring 6..10, south pole 11
  for i = 0; i < 5; i = i + 1 {
    let u = 1 + i
    let un = 1 + (i + 1) % 5
    let l = 6 + i
    let ln = 6 + (i + 1) % 5
    g.add_edge(0, u)
    g.add_edge(u, un)
    g.add_edge(u, l)
    g.add_edge(un, l)
    g.add_edge(l, ln)
    g.add_edge(11, l)
  }
  // Attach 3 extra parallel edges on (0, 1) -> 4-bond!
  g.add_edge(0, 1)
  g.add_edge(0, 1)
  g.add_edge(0, 1)
  // Attach a K4 on {10, 11, 12, 13} and a diamond series ear on (6, 7) using 14..19
  add_k4(g, 10, 11, 12, 13)
  g.add_edge(6, 14)
  g.add_edge(14, 15)
  g.add_edge(15, 7)
  g.add_edge(6, 16)
  g.add_edge(16, 17)
  g.add_edge(17, 7)
  g.add_edge(14, 18)
  g.add_edge(18, 19)
  g.add_edge(19, 15)
  g
}

/// 5. Non-planar K5 and K3,3 R-nodes glued via series-parallel bridges and 3-bonds
fn gen_kuratowski_hybrid() -> MultiGraph {
  let g = MultiGraph::new("kuratowski_hybrid", 19)
  // K5 on 0..4
  for i = 0; i < 5; i = i + 1 {
    for j = i + 1; j < 5; j = j + 1 {
      g.add_edge(i, j)
    }
  }
  // K3,3 on left {3, 5, 6}, right {4, 7, 8} glued along pair {3, 4}
  let left = [3, 5, 6]
  let right = [4, 7, 8]
  for i = 0; i < 3; i = i + 1 {
    for j = 0; j < 3; j = j + 1 {
      g.add_edge(left[i], right[j])
    }
  }
  // Attach planar wheel W_6 on hub 9, rim [7, 8, 10, 11, 12, 13]
  add_wheel(g, 9, [7, 8, 10, 11, 12, 13])
  // Attach series-parallel ear on (0, 1) with 14..18
  g.add_edge(0, 14)
  g.add_edge(14, 15)
  g.add_edge(15, 1)
  g.add_edge(14, 16)
  g.add_edge(16, 17)
  g.add_edge(17, 15)
  g.add_edge(0, 18)
  g.add_edge(18, 1)
  g
}

/// 6. 31-vertex Halin graph (3-connected cubic planar R-node) + nested diamond ladders
fn gen_halin_with_ladders() -> MultiGraph {
  // Complete binary tree of depth 4 (root 0, internal 1..14, leaves 15..30 => 31 vertices)
  // Note: root 0 has degree 2 in binary tree -> connect root 0 directly to leaf 22 (Wait: in Halin graph,
  // no vertex has degree 2! Make root have 3 children: 0 -> 1, 2, 3; each branches to 4 leaves -> 1 + 3 + 6 + 12 = 22!)
  // Let's build a clean ternary-root binary tree:
  // Level 0: 0 (children 1, 2, 3) -> deg 3
  // Level 1: 1 (4,5), 2 (6,7), 3 (8,9) -> deg 3
  // Level 2: 4 (10,11), 5 (12,13), 6 (14,15), 7 (16,17), 8 (18,19), 9 (20,21) -> deg 3
  // Leaves in cyclic order: 10..21 (12 leaves) connected in a cycle -> every leaf has deg 3!
  // Plus 2 attached diamond ladders on (10, 11) and (16, 17) -> +10 vertices = 32 vertices!
  let g = MultiGraph::new("halin_with_ladders", 32)
  g.add_edge(0, 1)
  g.add_edge(0, 2)
  g.add_edge(0, 3)
  g.add_edge(1, 4); g.add_edge(1, 5)
  g.add_edge(2, 6); g.add_edge(2, 7)
  g.add_edge(3, 8); g.add_edge(3, 9)
  for u = 4; u <= 9; u = u + 1 {
    let c1 = 10 + (u - 4) * 2
    g.add_edge(u, c1)
    g.add_edge(u, c1 + 1)
  }
  for i = 0; i < 12; i = i + 1 {
    g.add_edge(10 + i, 10 + (i + 1) % 12)
  }
  // Ladder 1 on (10, 11) with vertices 22..26
  g.add_edge(10, 22); g.add_edge(22, 23); g.add_edge(23, 11)
  g.add_edge(10, 24); g.add_edge(24, 25); g.add_edge(25, 11)
  g.add_edge(22, 26); g.add_edge(26, 23)
  // Ladder 2 on (16, 17) with vertices 27..31
  g.add_edge(16, 27); g.add_edge(27, 28); g.add_edge(28, 17)
  g.add_edge(16, 29); g.add_edge(29, 30); g.add_edge(30, 31); g.add_edge(31, 17)
  g
}

/// 7. Tree of 9 K4 cliques glued along shared edges (deep R-P-R-P tree)
fn gen_nested_k4_tree() -> MultiGraph {
  // Start with K4(0,1,2,3), then glue 8 more K4s on existing edges -> 4 + 8*2 = 20 vertices
  let g = MultiGraph::new("nested_k4_tree", 20)
  add_k4(g, 0, 1, 2, 3)
  let attach = [(0, 1), (1, 2), (2, 3), (3, 0), (4, 5), (6, 7), (8, 9), (10, 11)]
  for i = 0; i < 8; i = i + 1 {
    let (a, b) = attach[i]
    let c = 4 + i * 2
    let d = 5 + i * 2
    add_k4(g, a, b, c, d)
  }
  g
}

/// 8. Petersen graph (10V, 15E non-planar 3-connected R-node) + wheel + 3-bond
fn gen_petersen_spqr() -> MultiGraph {
  let g = MultiGraph::new("petersen_spqr", 20)
  // Outer pentagon 0..4, inner pentagram 5..9
  for i = 0; i < 5; i = i + 1 {
    g.add_edge(i, (i + 1) % 5)
    g.add_edge(i, 5 + i)
    g.add_edge(5 + i, 5 + (i + 2) % 5)
  }
  // Attach W_7 sharing (0, 1), hub 10, rim [0, 1, 11, 12, 13, 14, 15]
  add_wheel(g, 10, [0, 1, 11, 12, 13, 14, 15])
  // Attach parallel bond + triangles on (2, 3) using 16..19
  g.add_edge(2, 3)
  g.add_edge(2, 16); g.add_edge(16, 3)
  g.add_edge(2, 17); g.add_edge(17, 18); g.add_edge(18, 3)
  g.add_edge(17, 19); g.add_edge(19, 18)
  g
}

/// 9. 36-vertex Stacked Apollonian maximal planar triangulation (E = 3V - 6) + series-parallel ears
fn gen_apollonian_planar() -> MultiGraph {
  let g = MultiGraph::new("apollonian_planar", 42)
  // Start with K4 (0,1,2,3) with 4 triangular faces; iteratively stack a new vertex inside a face
  let faces : Array[(Int, Int, Int)] = [(0, 1, 2), (0, 1, 3), (0, 2, 3), (1, 2, 3)]
  add_k4(g, 0, 1, 2, 3)
  let mut next_v = 4
  let mut fi = 0
  while next_v < 34 {
    let (a, b, c) = faces[fi]
    fi = fi + 1
    let w = next_v
    next_v = next_v + 1
    g.add_edge(w, a)
    g.add_edge(w, b)
    g.add_edge(w, c)
    faces.push((a, b, w))
    faces.push((b, c, w))
    faces.push((c, a, w))
  }
  // Attach series-parallel ears on (0, 1) and (2, 3) using vertices 34..41
  g.add_edge(0, 34); g.add_edge(34, 35); g.add_edge(35, 1)
  g.add_edge(0, 36); g.add_edge(36, 37); g.add_edge(37, 1)
  g.add_edge(2, 38); g.add_edge(38, 39); g.add_edge(39, 3)
  g.add_edge(38, 40); g.add_edge(40, 41); g.add_edge(41, 39)
  g
}

/// 10. Deterministic 56-vertex biconnected ear-decomposition graph with separation pairs & chords
fn gen_ear_decomposed_56() -> MultiGraph {
  let g = MultiGraph::new("ear_decomposed_56", 56)
  // Start with a 6-cycle 0..5
  for i = 0; i < 6; i = i + 1 {
    g.add_edge(i, (i + 1) % 6)
  }
  // Add deterministic ears of length 1..4 attaching to existing vertices
  let mut state = 0x9E3779B9UL
  fn next_rand() -> Int {
    state = (state * 1664525UL + 1013904223UL) & 0xFFFFFFFFUL
    (state >> 8).to_int()
  }
  let mut cur = 6
  while cur < 56 {
    let u = next_rand() % cur
    let mut v = next_rand() % cur
    if v == u {
      v = (u + 1) % cur
    }
    let rem = 56 - cur
    let ear_len = 1 + (next_rand() % 3)
    let inner = if ear_len < rem { ear_len } else { rem }
    let mut prev = u
    for _k = 0; _k < inner; _k = _k + 1 {
      let w = cur
      cur = cur + 1
      g.add_edge(prev, w)
      prev = w
    }
    g.add_edge(prev, v)
  }
  // Add 18 deterministic chords & multi-edges to create mixed S/P/R components
  for _c = 0; _c < 18; _c = _c + 1 {
    let u = next_rand() % 56
    let mut v = next_rand() % 56
    if v == u {
      v = (u + 7) % 56
    }
    g.add_edge(u, v)
  }
  g
}

/// 11. Large 72-vertex composite SPQR mega-tree combining 3 polyhedra, 4 diamonds, 5 multi-bonds
fn gen_large_spqr_composite() -> MultiGraph {
  let g = MultiGraph::new("large_spqr_composite", 72)
  // Core 1: Wheel W_12 (hub 0, rim 1..12)
  add_wheel(g, 0, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
  // Core 2: Hexagonal prism (12V: 11,12,13..16 top; 17..22 bot) sharing (11, 12)
  add_prism(g, [11, 12, 13, 14, 15, 16], [17, 18, 19, 20, 21, 22])
  // Core 3: Wheel W_10 (hub 23, rim 21,22,24..31) sharing (21, 22)
  add_wheel(g, 23, [21, 22, 24, 25, 26, 27, 28, 29, 30, 31])
  // Core 4: Octagonal prism (16V: 30,31,32..37 top; 38..45 bot) sharing (30, 31)
  add_prism(g, [30, 31, 32, 33, 34, 35, 36, 37], [38, 39, 40, 41, 42, 43, 44, 45])
  // Core 5: Icosahedron (12V: 44,45,46..55) sharing (44, 45)
  let ico = [44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55]
  for i = 0; i < 5; i = i + 1 {
    let u = ico[1 + i]
    let un = ico[1 + (i + 1) % 5]
    let l = ico[6 + i]
    let ln = ico[6 + (i + 1) % 5]
    g.add_edge(ico[0], u)
    g.add_edge(u, un)
    g.add_edge(u, l)
    g.add_edge(un, l)
    g.add_edge(l, ln)
    g.add_edge(ico[11], l)
  }
  // 4 nested diamond ladders on separation pairs using vertices 56..71
  let pairs = [(1, 2), (14, 15), (26, 27), (54, 55)]
  for pi = 0; pi < 4; pi = pi + 1 {
    let (a, b) = pairs[pi]
    let v0 = 56 + pi * 4
    g.add_edge(a, v0); g.add_edge(v0, v0 + 1); g.add_edge(v0 + 1, b)
    g.add_edge(a, v0 + 2); g.add_edge(v0 + 2, v0 + 3); g.add_edge(v0 + 3, b)
    g.add_edge(v0, v0 + 2)
    g.add_edge(a, b) // extra parallel bond
  }
  // Extra multi-bonds across joints
  g.add_edge(11, 12)
  g.add_edge(21, 22)
  g.add_edge(30, 31)
  g.add_edge(44, 45)
  g
}

/// 12. Nested double-wheel + K3,3 + subdivided polyhedron hybrid
fn gen_mixed_spqr_stress() -> MultiGraph {
  let g = MultiGraph::new("mixed_spqr_stress", 34)
  // Double wheel on 0..11 (hubs 0, 1; shared rim 2..11)
  let rim = [2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
  add_wheel(g, 0, rim)
  for i = 0; i < 10; i = i + 1 {
    g.add_edge(1, rim[i])
  }
  // Attach K3,3 on {10, 12, 13} x {11, 14, 15}
  let l = [10, 12, 13]
  let r = [11, 14, 15]
  for i = 0; i < 3; i = i + 1 {
    for j = 0; j < 3; j = j + 1 {
      g.add_edge(l[i], r[j])
    }
  }
  // Attach 3 K4s in a ring-chain off {14, 15} and series paths up to 33
  add_k4(g, 14, 15, 16, 17)
  add_k4(g, 16, 17, 18, 19)
  add_k4(g, 18, 19, 20, 21)
  // Series paths with internal parallel triangles on (2, 3), (4, 5), (6, 7), (20, 21)
  let sp = [(2, 3), (4, 5), (6, 7), (20, 21)]
  for i = 0; i < 4; i = i + 1 {
    let (a, b) = sp[i]
    let x = 22 + i * 3
    g.add_edge(a, x); g.add_edge(x, x + 1); g.add_edge(x + 1, b)
    g.add_edge(x, x + 2); g.add_edge(x + 2, x + 1)
    g.add_edge(a, b)
  }
  g
}

fn build_corpus() -> Array[MultiGraph] {
  [
    gen_nested_series_parallel(),
    gen_wheel_bond_chain(),
    gen_polyhedra_spqr_tree(),
    gen_icosahedron_augmented(),
    gen_kuratowski_hybrid(),
    gen_halin_with_ladders(),
    gen_nested_k4_tree(),
    gen_petersen_spqr(),
    gen_apollonian_planar(),
    gen_ear_decomposed_56(),
    gen_large_spqr_composite(),
    gen_mixed_spqr_stress(),
  ]
}
