// Benchmark Entrypoint: Streaming jq-subset pipe/map/select expression VM on WasmGC

pub fn benchmark() -> UInt64 {
  let pipelines = get_jq_pipelines()
  let compiled_ops : Array[(Int, StreamOp)] = []
  let mut h : UInt64 = 0xcbf29ce484222325UL

  // Stage 1: Lex, parse, and compile all 18 jq filter pipelines into WasmGC streaming closures
  for i = 0; i < pipelines.length(); i = i + 1 {
    let p = pipelines[i]
    let ast = try parse_jq(p.filter) catch {
      _ => abort("jq filter parse failed")
    }
    let op = compile_filter(ast)
    compiled_ops.push((p.doc_kind, op))
    h = hash_str(h, p.name)
  }

  // Stage 2: Parse realistic JSON documents via moonbitlang/core/json and stream through jq VM
  let total_emitted : Ref[UInt64] = { val: 0UL }
  let hash_ref : Ref[UInt64] = { val: h }
  let root_env = JqEnv::empty()
  let buf = Buffer(capacity=256)

  for round = 0; round < 3; round = round + 1 {
    let doc0 = try parse_json_doc(generate_catalog_json(round)) catch {
      _ => abort("catalog json parse failed")
    }
    let doc1 = try parse_json_doc(generate_telemetry_json(round)) catch {
      _ => abort("telemetry json parse failed")
    }
    let doc2 = try parse_json_doc(generate_k8s_mesh_json(round)) catch {
      _ => abort("k8s mesh json parse failed")
    }
    let docs = [doc0, doc1, doc2]

    for pi = 0; pi < compiled_ops.length(); pi = pi + 1 {
      let (kind, op) = compiled_ops[pi]
      let input_doc = docs[kind]
      let pipe_count : Ref[UInt64] = { val: 0UL }
      try
        op(input_doc, root_env, fn(out_val) {
          pipe_count.val = pipe_count.val + 1UL
          total_emitted.val = total_emitted.val + 1UL
          hash_ref.val = hash_jval(hash_ref.val, out_val)
        })
      catch {
        _ => abort("unexpected uncaught jq runtime error")
      }
      hash_ref.val = mix64(hash_ref.val, pipe_count.val)
      if round == 0 {
        buf.write_uint64_le(pipe_count.val)
      }
    }
  }

  if total_emitted.val < 350UL {
    abort("expected rich jq streaming output volume")
  }

  let summary = buf.to_bytes()
  for i = 0; i < summary.length(); i = i + 1 {
    hash_ref.val = mix64(hash_ref.val, summary[i].to_uint64())
  }
  hash_ref.val = mix64(hash_ref.val, total_emitted.val)
  hash_ref.val
}
