// ============================================================================
// Synthetic Multi-Label Property Graph Dataset + OpenCypher Query Suite
// ============================================================================

fn splitmix(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn build_property_graph() -> PropertyGraph {
  let g = PropertyGraph::new()
  let mut rng = 0xC79E7_2026_1218UL

  // 1. 12 Companies (vertices 0..11)
  let tiers = ["enterprise", "growth", "startup"]
  let regions = ["us-east", "eu-west", "ap-south"]
  for c = 0; c < 12; c = c + 1 {
    ignore(g.add_vertex(
      ["Company", "Org"],
      [
        ("name", PStr("Co_" + c.to_string())),
        ("tier", PStr(tiers[c % 3])),
        ("region", PStr(regions[c % 3])),
        ("employees", PInt((50 + c * 80).to_int64())),
      ],
    ))
  }

  // 2. 64 Persons (vertices 12..75)
  let roles = ["eng", "pm", "sre", "ml"]
  for p = 0; p < 64; p = p + 1 {
    rng = splitmix(rng)
    let age = (22 + (rng % 35UL).to_int()).to_int64()
    ignore(g.add_vertex(
      ["Person"],
      [
        ("name", PStr("User_" + p.to_string())),
        ("age", PInt(age)),
        ("role", PStr(roles[p % 4])),
        ("active", PBool((p % 5) != 0)),
      ],
    ))
  }

  // 3. 36 Posts (vertices 76..111)
  for p = 0; p < 36; p = p + 1 {
    rng = splitmix(rng)
    let score = (10 + (rng % 150UL).to_int()).to_int64()
    ignore(g.add_vertex(
      ["Post"],
      [
        ("title", PStr("Post_" + p.to_string())),
        ("score", PInt(score)),
      ],
    ))
  }

  // 4. 48 Microservices (vertices 112..159)
  for s = 0; s < 48; s = s + 1 {
    rng = splitmix(rng)
    let qps = (100 + (rng % 5000UL).to_int()).to_int64()
    ignore(g.add_vertex(
      ["Service"],
      [
        ("name", PStr("svc-" + s.to_string())),
        ("region", PStr(regions[s % 3])),
        ("critical", PBool((s % 3) == 0)),
        ("qps", PInt(qps)),
      ],
    ))
  }

  // Edges: Person -[:WORKS_AT]-> Company
  for p = 0; p < 64; p = p + 1 {
    ignore(g.add_edge(12 + p, p % 12, "WORKS_AT", [("since", PInt((2018 + (p % 7)).to_int64()))]))
  }

  // Edges: Person -[:KNOWS]-> Person (sparse social graph with multi-hop paths)
  for p = 0; p < 64; p = p + 1 {
    ignore(g.add_edge(12 + p, 12 + ((p + 1) % 64), "KNOWS", [("weight", PInt(2L))]))
    ignore(g.add_edge(12 + p, 12 + ((p * 7 + 3) % 64), "KNOWS", [("weight", PInt(1L))]))
    if (p % 3) == 0 {
      ignore(g.add_edge(12 + p, 12 + ((p + 13) % 64), "KNOWS", [("weight", PInt(3L))]))
    }
  }

  // Edges: Person -[:AUTHORED]-> Post and Person -[:LIKED]-> Post
  for p = 0; p < 36; p = p + 1 {
    let author = 12 + (p * 3) % 64
    ignore(g.add_edge(author, 76 + p, "AUTHORED", []))
    for k = 1; k <= 5; k = k + 1 {
      let liker = 12 + ((p * 5 + k * 7) % 64)
      ignore(g.add_edge(liker, 76 + p, "LIKED", []))
    }
  }

  // Edges: Service -[:CALLS]-> Service (DAG + limited cycles for *2..3 path search)
  for s = 0; s < 48; s = s + 1 {
    let t1 = (s + 1) % 48
    let t2 = (s + 5) % 48
    ignore(g.add_edge(112 + s, 112 + t1, "CALLS", [("p99_ms", PInt((5 + (s % 20)).to_int64()))]))
    if (s % 2) == 0 {
      ignore(g.add_edge(112 + s, 112 + t2, "CALLS", [("p99_ms", PInt((12 + (s % 30)).to_int64()))]))
    }
  }

  g.build_csr()
  g
}

fn run_cypher_workload() -> UInt64 {
  let g = build_property_graph()

  let queries = [
    // Q1: 1..2 hop KNOWS traversal + WORKS_AT edge property filter + label & property filters + aggregation
    "MATCH (a:Person)-[:KNOWS*1..2]->(b:Person)-[w:WORKS_AT]->(c:Company) WHERE a.age >= 40 AND w.since >= 2020 AND c.tier = 'enterprise' RETURN b.role, c.name, COUNT(a) ORDER BY c.name ASC LIMIT 20",
    // Q2: Variable-length 2..3 hop microservice dependency chain with boolean & string filters
    "MATCH (s:Service)-[:CALLS*2..3]->(t:Service) WHERE s.region = 'us-east' AND t.critical = true RETURN s.name, t.name, SUM(t.qps) ORDER BY t.name DESC LIMIT 25",
    // Q3: Bidirectional fan-in pattern (Author -> Post <- Liker) with non-equality check
    "MATCH (u:Person)-[:AUTHORED]->(p:Post)<-[:LIKED]-(f:Person) WHERE u.age < f.age AND p.score >= 60 RETURN p.title, COUNT(f) ORDER BY p.title ASC LIMIT 30",
    // Q4: Triangle pattern binding 'a' on both ends via CSR ExpandInto!
    "MATCH (a:Person)-[:KNOWS]->(b:Person)-[:KNOWS]->(c:Person)-[:KNOWS]->(a:Person) WHERE a.active = true RETURN a.name, b.name, c.name LIMIT 15",
    // Q5: Undirected KNOWS join + OR predicate
    "MATCH (a:Person)-[:KNOWS]-(b:Person) WHERE (a.role = 'ml' OR a.role = 'sre') AND b.age >= 45 RETURN a.role, COUNT(*) LIMIT 10",
  ]

  let mut h = 14695981039346656037UL
  for i = 0; i < queries.length(); i = i + 1 {
    let ast = parse_cypher(queries[i])
    let res = execute_cypher(g, ast)
    if res.rows_matched_pre_agg == 0 || res.output_rows.length() == 0 {
      return 0xDEAD0001UL | i.to_uint64()
    }
    h = fnv_mix(h, res.rows_matched_pre_agg.to_uint64())
    h = fnv_mix(h, res.output_rows.length().to_uint64())
    h = fnv_mix(h, res.result_hash)
  }
  h = fnv_mix(h, g.vertices.length().to_uint64())
  h = fnv_mix(h, g.edges.length().to_uint64())
  h
}
