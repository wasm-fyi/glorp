///|
fn fnv1a64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

///|
pub fn benchmark() -> UInt64 {
  let schema = build_edge_schema_costs()
  let corpus = get_query_corpus()

  let mut vars1 : @sorted_map.SortedMap[String, GqlValue] = @sorted_map.new()
  vars1 = vars1.add("limit", IntVal(6))
  vars1 = vars1.add("withEmail", BoolVal(true))
  vars1 = vars1.add("q", StringVal("webassembly"))

  let policy_strict : FirewallPolicy = {
    max_depth: 7,
    max_cost: 2500,
    max_aliases: 8,
    allow_introspection: false,
    default_list_mult: 10,
  }

  let policy_relaxed : FirewallPolicy = {
    max_depth: 12,
    max_cost: 10000,
    max_aliases: 16,
    allow_introspection: true,
    default_list_mult: 10,
  }

  let mut h = 14695981039346656037UL

  // Pass 1: Strict edge firewall policy (verify exact expected allow/reject verdicts)
  for i = 0; i < corpus.length(); i = i + 1 {
    let qc = corpus[i]
    let v = analyze_query(qc.query, schema, vars1, policy_strict)
    match v {
      Allowed(d, c, a, f) => {
        if !qc.expect_allowed {
          return 0xDEAD1000UL | i.to_uint64()
        }
        h = fnv1a64(h, 1UL)
        h = fnv1a64(h, d.to_uint64())
        h = fnv1a64(h, c.to_uint64())
        h = fnv1a64(h, a.to_uint64())
        h = fnv1a64(h, f.to_uint64())
      }
      Rejected(reason, d, c, a) => {
        if qc.expect_allowed || reason != qc.expect_reason {
          return 0xDEAD2000UL | (i.to_uint64() << 8) | reason.to_uint64()
        }
        h = fnv1a64(h, 0UL)
        h = fnv1a64(h, reason.to_uint64())
        h = fnv1a64(h, d.to_uint64())
        h = fnv1a64(h, c.to_uint64())
        h = fnv1a64(h, a.to_uint64())
      }
    }
  }

  // Pass 2: Relaxed internal-gateway policy with higher pagination variables
  let mut vars2 : @sorted_map.SortedMap[String, GqlValue] = @sorted_map.new()
  vars2 = vars2.add("limit", IntVal(15))
  vars2 = vars2.add("withEmail", BoolVal(false))
  vars2 = vars2.add("q", StringVal("edge-cdn"))

  for i = 0; i < corpus.length(); i = i + 1 {
    let qc = corpus[i]
    let v = analyze_query(qc.query, schema, vars2, policy_relaxed)
    match v {
      Allowed(d, c, a, f) => {
        h = fnv1a64(h, 1UL)
        h = fnv1a64(h, d.to_uint64())
        h = fnv1a64(h, c.to_uint64())
        h = fnv1a64(h, a.to_uint64())
        h = fnv1a64(h, f.to_uint64())
      }
      Rejected(reason, d, c, a) => {
        h = fnv1a64(h, 2UL)
        h = fnv1a64(h, reason.to_uint64())
        h = fnv1a64(h, d.to_uint64())
        h = fnv1a64(h, c.to_uint64())
        h = fnv1a64(h, a.to_uint64())
      }
    }
  }

  h
}
