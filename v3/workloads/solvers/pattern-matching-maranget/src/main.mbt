fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn serialize_pat_buf(p : Pat, buf : @buffer.Buffer) -> Unit {
  match p {
    PWild => buf.write_byte(b'\x01')
    PInt(n) => {
      buf.write_byte(b'\x02')
      buf.write_int_le(n)
    }
    POr(a, b) => {
      buf.write_byte(b'\x03')
      serialize_pat_buf(a, buf)
      serialize_pat_buf(b, buf)
    }
    PCtor(tid, tag, subs) => {
      buf.write_byte(b'\x04')
      buf.write_int_le(tid)
      buf.write_int_le(tag)
      buf.write_int_le(subs.length())
      for i = 0; i < subs.length(); i = i + 1 {
        serialize_pat_buf(subs[i], buf)
      }
    }
  }
}

fn run_suite(
  rows : Array[(Array[Pat], Int)],
  arity : Int,
  types : Array[TypeSig],
  expect_exhaustive : Bool,
  expected_useless : Array[Int],
  samples : Array[Array[Term]],
  h : UInt64,
) -> UInt64 {
  let dt = compile_patterns(rows, arity, types)
  let (nodes, switches, depth) = tree_stats(dt)

  let raw_rows = Array::makei(rows.length(), fn(i) {
    let (pats, _) = rows[i]
    pats
  })
  let witness_opt = find_missing_witness(raw_rows, arity, types)
  let is_exhaustive = match witness_opt {
    None => true
    Some(_) => false
  }
  if is_exhaustive != expect_exhaustive {
    panic()
  }

  let useless = find_useless_clauses(rows, types)
  if useless != expected_useless {
    panic()
  }

  let mut acc = fnv1a_u64(h, nodes.to_uint64())
  acc = fnv1a_u64(acc, switches.to_uint64())
  acc = fnv1a_u64(acc, depth.to_uint64())
  acc = fnv1a_u64(acc, useless.length().to_uint64())

  match witness_opt {
    Some(w) => {
      let buf = @buffer.Buffer()
      for i = 0; i < w.length(); i = i + 1 {
        serialize_pat_buf(w[i], buf)
      }
      let bytes = buf.to_bytes()
      for i = 0; i < bytes.length(); i = i + 1 {
        acc = fnv1a_u64(acc, bytes[i].to_uint64())
      }
    }
    None => ()
  }

  // Verify semantic equivalence between compiled DecisionTree and naive pattern interpreter
  for i = 0; i < samples.length(); i = i + 1 {
    let s = samples[i]
    let got_tree = eval_tree(dt, s)
    let got_naive = eval_naive(rows, s)
    if got_tree != got_naive {
      panic()
    }
    if expect_exhaustive && got_tree < 0 {
      panic()
    }
    acc = fnv1a_u64(acc, got_tree.to_uint64())
  }
  acc
}

pub fn benchmark() -> UInt64 {
  let types = build_type_sigs()
  let rng = Ref(0xDEADBEEFCAFE1234UL)
  let mut h = 14695981039346656037UL

  // 1. Complete RBT balance
  let (r1, a1) = suite_rbt_balance_complete()
  let s1 : Array[Array[Term]] = Array::makei(250, fn(_) {
    [
      gen_color(rng),
      gen_rbt(rng, 3),
      TInt((rng.val % 10UL).to_int()),
      gen_rbt(rng, 3),
    ]
  })
  h = run_suite(r1, a1, types, true, [], s1, h)

  // 2. Incomplete RBT match (must synthesize missing witness)
  let (r2, a2) = suite_rbt_incomplete()
  let s2 : Array[Array[Term]] = Array::makei(250, fn(_) {
    [
      gen_color(rng),
      gen_rbt(rng, 2),
      TInt((rng.val % 10UL).to_int()),
      gen_rbt(rng, 2),
    ]
  })
  h = run_suite(r2, a2, types, false, [], s2, h)

  // 3. Algebraic Expr simplifier with Or-patterns & 2 redundant clauses (2, 6)
  let (r3, a3) = suite_expr_simplify()
  let s3 : Array[Array[Term]] = Array::makei(300, fn(_) { [gen_expr(rng, 3)] })
  h = run_suite(r3, a3, types, true, [2, 6], s3, h)

  // 4. Nested List[Option[Expr]]
  let (r4, a4) = suite_list_option_expr()
  let s4 : Array[Array[Term]] = Array::makei(300, fn(_) { [gen_list_opt(rng, 4)] })
  h = run_suite(r4, a4, types, true, [], s4, h)

  // 5. 3-way Bool3 gate
  let (r5, a5) = suite_bool3_gate()
  let s5 : Array[Array[Term]] = Array::makei(300, fn(_) {
    [gen_bool3(rng), gen_bool3(rng), gen_bool3(rng)]
  })
  h = run_suite(r5, a5, types, true, [], s5, h)

  h
}
