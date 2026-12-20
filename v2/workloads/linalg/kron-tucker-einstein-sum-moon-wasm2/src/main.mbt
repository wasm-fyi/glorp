// Benchmark entry point for general Einstein summation contraction planner
// and strided transpose + GEMM execution engine.

fn mix64(h : UInt64, x : UInt64) -> UInt64 {
  let mut z = h ^ x
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn quantize_double(v : Double, scale : Double) -> UInt64 {
  let q = (v * scale).round().to_int64()
  q.reinterpret_as_uint64()
}

fn build_dim_map(pairs : Array[(Char, Int)]) -> @hashmap.HashMap[Char, Int] {
  let m : @hashmap.HashMap[Char, Int] = @hashmap.new()
  for i = 0; i < pairs.length(); i = i + 1 {
    let (k, v) = pairs[i]
    m[k] = v
  }
  m
}

fn run_case(
  expr : String,
  dim_pairs : Array[(Char, Int)],
  seed_base : UInt64,
  verify_naive : Bool,
) -> (UInt64, Int64, Int64) {
  let dims = build_dim_map(dim_pairs)
  let spec = parse_einsum(expr, dims)

  let tensors : Array[Tensor] = []
  for i = 0; i < spec.input_labels.length(); i = i + 1 {
    let lbls = spec.input_labels[i]
    let shape : Array[Int] = []
    for j = 0; j < lbls.length(); j = j + 1 {
      shape.push(spec.dim_sizes[lbls[j]])
    }
    tensors.push(Tensor::new_seeded(shape, seed_base + i.to_uint64() * 131UL))
  }

  let plan = plan_optimal_dp(spec)
  let opt_flops = plan_total_flops(plan)
  let naive_flops = naive_left_to_right_flops(spec)
  let greedy_flops = plan_greedy_pq(spec)

  let (out_t, _) = execute_plan(plan, tensors)

  // Cross-check optimal contraction against sequential left-to-right contraction
  if verify_naive && tensors.length() >= 2 {
    let mut acc = tensors[0]
    let mut acc_lbls = spec.input_labels[0]
    let out_mask = labels_to_mask(spec.output_labels)
    for step = 1; step < tensors.length(); step = step + 1 {
      let mut rem_mask = out_mask
      for j = step + 1; j < tensors.length(); j = j + 1 {
        rem_mask = rem_mask | labels_to_mask(spec.input_labels[j])
      }
      let next_lbls = if step == tensors.length() - 1 {
        spec.output_labels.copy()
      } else {
        let m = (labels_to_mask(acc_lbls) | labels_to_mask(spec.input_labels[step])) & rem_mask
        mask_to_labels(m, spec.num_labels)
      }
      acc = contract_pair(acc, acc_lbls, tensors[step], spec.input_labels[step], next_lbls)
      acc_lbls = next_lbls
    }
    let mut max_diff = 0.0
    for i = 0; i < out_t.data.length(); i = i + 1 {
      let d = (out_t.data[i] - acc.data[i]).abs()
      if d > max_diff {
        max_diff = d
      }
    }
    if max_diff > 1.0e-8 {
      abort("einsum contraction mismatch")
    }
  }

  let mut h = 0x9E3779B97F4A7C15UL
  h = mix64(h, opt_flops.reinterpret_as_uint64())
  h = mix64(h, greedy_flops.reinterpret_as_uint64())
  h = mix64(h, naive_flops.reinterpret_as_uint64())
  h = mix64(h, quantize_double(out_t.frobenius_norm(), 1000000.0))
  let n = out_t.data.length()
  let stride = if n > 64 { n / 64 } else { 1 }
  for i = 0; i < n; i = i + stride {
    h = mix64(h, quantize_double(out_t.data[i], 1000000.0))
  }
  (h, opt_flops, naive_flops)
}

pub fn benchmark() -> UInt64 {
  let mut h = 0xCBF29CE484222325UL

  // Case 1: Asymmetric matrix chain where DP parenthesization saves >10x FLOPs over naive
  let (h1, opt1, naive1) = run_case(
    "ab,bc,cd,de,ef->af",
    [('a', 4), ('b', 36), ('c', 5), ('d', 40), ('e', 6), ('f', 32)],
    0x1001UL,
    true,
  )
  if opt1 >= naive1 {
    abort("expected DP order to beat naive chain")
  }
  h = mix64(h, h1)

  // Case 2: 4-mode Tucker core-factor reconstruction (G x_1 U_1 x_2 U_2 x_3 U_3 x_4 U_4)
  let (h2, opt2, naive2) = run_case(
    "pqrs,ip,jq,kr,ls->ijkl",
    [
      ('p', 5),
      ('q', 5),
      ('r', 5),
      ('s', 5),
      ('i', 12),
      ('j', 10),
      ('k', 9),
      ('l', 8),
    ],
    0x2002UL,
    false,
  )
  if opt2 <= 0L || naive2 <= 0L {
    abort("invalid flop count")
  }
  h = mix64(h, h2)

  // Case 3: Batched Kronecker-coupled 3D tensor contraction across shared batch mode 'b'
  let (h3, _, _) = run_case(
    "bia,bjc,bkd,acd->bijk",
    [
      ('b', 3),
      ('i', 8),
      ('j', 8),
      ('k', 7),
      ('a', 6),
      ('c', 5),
      ('d', 5),
    ],
    0x3003UL,
    true,
  )
  h = mix64(h, h3)

  // Case 4: 5-site Matrix Product State (MPS) tensor network contraction
  let (h4, opt4, naive4) = run_case(
    "ia,ajb,bkc,cld,dm->ijklm",
    [
      ('i', 5),
      ('j', 4),
      ('k', 4),
      ('l', 4),
      ('m', 5),
      ('a', 6),
      ('b', 8),
      ('c', 8),
      ('d', 6),
    ],
    0x4004UL,
    false,
  )
  if opt4 <= 0L || naive4 <= 0L {
    abort("invalid mps flop count")
  }
  h = mix64(h, h4)

  // Case 5: Outer + inner contraction with trace-style cross-index coupling
  let (h5, _, _) = run_case(
    "ik,kj,ijp,pq->jq",
    [('i', 10), ('k', 12), ('j', 9), ('p', 7), ('q', 11)],
    0x5005UL,
    true,
  )
  h = mix64(h, h5)

  h
}
