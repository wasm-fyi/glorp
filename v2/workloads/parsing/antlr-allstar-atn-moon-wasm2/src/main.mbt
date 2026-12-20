fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 0x100000001B3UL
}

fn build_corpus() -> Array[String] {
  [
    "struct Vec<T, A> { data: Ptr<T>, len: usize, cap: usize }",
    "let f: Fn<Map<String, Vec<i32>>, bool> = (a: Map<String, Vec<i32>>, b: i32) => a.get(b) + 1;",
    "let c = (Vec<Map<K, V>>) raw_ptr.cast<u64>(16);",
    "let cmp = a < b + c < d;",
    "let g = transform<Map<String, List<Tuple<i32, f64>>>, Set<u32>>(items, (x: i32, y: i32) => x * y + (i32) z);",
    "fn solve(grid: Matrix<f64>, n: i32) -> Result<Vec<i32>, Err> { if (n < 10) { return ok(n); } else { return solve(grid, n - 1); } }",
    "let nested = ((((a + b) * c) - d) + ((x: i32, y: Vec<i32>, z: bool) => x + y[0]));",
    "let cast_vs_grp = (Matrix<Vec<f32>>) buf[i].slice<u8>(0, 64) + (u32) offset;",
    "fn dispatch(cb: Fn<Event, Unit>) -> Unit { let r = cb((e: Event) => e.code == 200); return r; }",
    "let chain = factory<Builder<Config<Node<Leaf>>>>(cfg).build(1, 2).run<Async<i64>>(ctx);",
  ]
}

pub fn benchmark() -> UInt64 {
  let gram = build_allstar_grammar()
  let num_decs = gram.atn.decision_to_state.length()
  let dfas : Array[DecisionDFA] = []
  let mut d = 0
  while d < num_decs {
    dfas.push(DecisionDFA::new(d, gram.atn.decision_to_state[d]))
    d = d + 1
  }

  let tel : SimTelemetry = {
    closure_steps: 0,
    reach_calls: 0,
    ctx_merges: 0,
    sll_predictions: 0,
    ll_upgrades: 0,
    dfa_states_created: 0,
    dfa_cache_hits: 0,
    dfa_tail_steps: 0,
  }

  let corpus = build_corpus()
  let mut acc : UInt64 = 0x9E3779B97F4A7C15UL

  // Pass 1: Cold ALL(*) SLL/LL DFA construction
  let cold_hashes : Array[UInt64] = []
  let cold_nodes : Array[Int] = []
  let mut i = 0
  while i < corpus.length() {
    let (nodes, dh) = parse_program(gram, dfas, corpus[i], tel)
    cold_nodes.push(nodes)
    cold_hashes.push(dh)
    acc = fnv_mix(acc, nodes.to_uint64())
    acc = fnv_mix(acc, dh)
    i = i + 1
  }

  // Pass 2 & 3: Warm DFA-cached execution, verifying 100% identical predictions!
  let mut pass = 0
  while pass < 3 {
    let mut j = 0
    while j < corpus.length() {
      let (nodes, dh) = parse_program(gram, dfas, corpus[j], tel)
      if nodes != cold_nodes[j] || dh != cold_hashes[j] {
        return 0xBAD0000000000001UL
      }
      acc = fnv_mix(acc, dh ^ pass.to_uint64())
      j = j + 1
    }
    pass = pass + 1
  }

  acc = fnv_mix(acc, tel.closure_steps.to_uint64())
  acc = fnv_mix(acc, tel.reach_calls.to_uint64())
  acc = fnv_mix(acc, tel.ctx_merges.to_uint64())
  acc = fnv_mix(acc, tel.sll_predictions.to_uint64())
  acc = fnv_mix(acc, tel.ll_upgrades.to_uint64())
  acc = fnv_mix(acc, tel.dfa_states_created.to_uint64())
  acc = fnv_mix(acc, tel.dfa_cache_hits.to_uint64())
  acc = fnv_mix(acc, tel.dfa_tail_steps.to_uint64())
  acc
}
