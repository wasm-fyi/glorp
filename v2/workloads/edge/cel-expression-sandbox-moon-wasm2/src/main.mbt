// Benchmark Entrypoint: Common Expression Language (CEL) Type-Checked AST VM on WasmGC

pub fn benchmark() -> UInt64 {
  let reg = TypeRegistry::new()
  let rule_specs = get_policy_rules()
  let envoy_rules : Array[CompiledRule] = []
  let k8s_rules : Array[CompiledRule] = []
  let mut h : UInt64 = 0xcbf29ce484222325UL

  // Stage 1: Lex, parse, macro-expand, static typecheck, and closure-compile all 24 CEL policies
  for i = 0; i < rule_specs.length(); i = i + 1 {
    let spec = rule_specs[i]
    let compiled = try compile_rule(reg, spec.id, spec.domain, spec.expr) catch {
      _ => abort("CEL policy compilation failed")
    }
    h = hash_str(h, compiled.id)
    h = mix64(h, compiled.inferred_type.tag_id())
    h = mix64(h, compiled.ast_nodes.to_uint64())
    if spec.domain == "envoy" {
      envoy_rules.push(compiled)
    } else {
      k8s_rules.push(compiled)
    }
  }

  // Stage 2: Evaluate Envoy & Kubernetes admission workloads with short-circuit logic & error traps
  let rng = Rng::new(0x9E3779B97F4A7C15UL)
  let mut allow_count : UInt64 = 0UL
  let mut deny_count : UInt64 = 0UL
  let mut trap_count : UInt64 = 0UL
  let mut verdict_count : UInt64 = 0UL
  let buf = Buffer(capacity=512)

  // 64 Envoy requests * 12 rules = 768 evaluations
  for req_idx = 0; req_idx < 64; req_idx = req_idx + 1 {
    let env = build_envoy_env(rng, req_idx)
    for r = 0; r < envoy_rules.length(); r = r + 1 {
      let rule = envoy_rules[r]
      match try_eval_fn(rule.eval_fn, env) {
        OkVal(val) => {
          h = hash_cel_val(h, val)
          match val {
            VSmall(TagTrue) => allow_count = allow_count + 1UL
            VSmall(TagFalse) => deny_count = deny_count + 1UL
            VMessage(_, _) => verdict_count = verdict_count + 1UL
            _ => ()
          }
        }
        ErrVal(err) => {
          trap_count = trap_count + 1UL
          let code : UInt64 = match err {
            NoSuchField(_) => 0xE1UL
            NoSuchKey(_) => 0xE2UL
            NoSuchIdent(_) => 0xE3UL
            DivisionByZero => 0xE4UL
            IndexOutOfBounds(_) => 0xE5UL
            TypeMismatch(_) => 0xE6UL
            NoSuchOverload(_) => 0xE7UL
            InvalidArgument(_) => 0xE8UL
          }
          h = mix64(h, code)
        }
      }
    }
  }

  // 64 Kubernetes AdmissionReviews * 12 rules = 768 evaluations
  for adm_idx = 0; adm_idx < 64; adm_idx = adm_idx + 1 {
    let env = build_k8s_env(rng, adm_idx)
    for r = 0; r < k8s_rules.length(); r = r + 1 {
      let rule = k8s_rules[r]
      match try_eval_fn(rule.eval_fn, env) {
        OkVal(val) => {
          h = hash_cel_val(h, val)
          match val {
            VSmall(TagTrue) => allow_count = allow_count + 1UL
            VSmall(TagFalse) => deny_count = deny_count + 1UL
            _ => ()
          }
        }
        ErrVal(err) => {
          trap_count = trap_count + 1UL
          let code : UInt64 = match err {
            NoSuchField(_) => 0xF1UL
            NoSuchKey(_) => 0xF2UL
            NoSuchIdent(_) => 0xF3UL
            DivisionByZero => 0xF4UL
            IndexOutOfBounds(_) => 0xF5UL
            TypeMismatch(_) => 0xF6UL
            NoSuchOverload(_) => 0xF7UL
            InvalidArgument(_) => 0xF8UL
          }
          h = mix64(h, code)
        }
      }
    }
  }

  // Sanity invariants: genuine mix of allows, denies, struct verdicts, and caught error traps
  if allow_count < 100UL || deny_count < 100UL || trap_count < 10UL || verdict_count != 64UL {
    abort("unexpected CEL evaluation statistics")
  }

  buf.write_uint64_le(allow_count)
  buf.write_uint64_le(deny_count)
  buf.write_uint64_le(trap_count)
  buf.write_uint64_le(verdict_count)
  let summary = buf.to_bytes()
  for i = 0; i < summary.length(); i = i + 1 {
    h = mix64(h, summary[i].to_uint64())
  }
  h
}
