// ============================================================================
// Benchmark Entrypoint: Robinson Unification & Hindley-Milner Type Inference
// ============================================================================

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 14695981039346656037UL
  let valid = build_valid_programs()
  let bad = build_ill_typed_programs()

  // Run multiple passes with fresh TypeCtx to exercise unification, generalization & DAG pruning
  for round = 0; round < 20; round = round + 1 {
    let ctx = TypeCtx::new()
    let prelude = build_prelude(ctx)

    for i = 0; i < valid.length(); i = i + 1 {
      try {
        let ty = infer(ctx, prelude, 0, valid[i])
        let (th, nvars, nnodes) = canonical_type_hash(ty)
        if round == 0 {
          h = mix64(h, i.to_uint64())
          h = mix64(h, th)
          h = mix64(h, nvars.to_uint64())
          h = mix64(h, nnodes.to_uint64())
        }
      } catch {
        _ => abort("valid ML program failed type inference")
      }
    }

    for j = 0; j < bad.length(); j = j + 1 {
      let err_code = try {
        let _ = infer(ctx, prelude, 0, bad[j])
        0UL
      } catch {
        OccursCheck(id, lvl) => 0x1000UL + id.to_uint64() + lvl.to_uint64()
        TypeMismatch(a, b) => 0x2000UL + (a.to_uint64() << 8) + b.to_uint64()
        UnboundVar(name) => 0x3000UL + name.length().to_uint64()
      }
      if err_code == 0UL {
        abort("ill-typed program unexpectedly passed inference")
      }
      if round == 0 {
        h = mix64(h, err_code)
      }
    }

    if round == 0 {
      h = mix64(h, ctx.unifications.to_uint64())
      h = mix64(h, ctx.generalizations.to_uint64())
      h = mix64(h, ctx.instantiations.to_uint64())
      h = mix64(h, ctx.next_id.to_uint64())
    }
  }

  h
}
