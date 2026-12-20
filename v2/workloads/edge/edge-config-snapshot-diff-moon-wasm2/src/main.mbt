// Benchmark Entrypoint: Edge PoP JSON Config Snapshot Diff & Atomic Rollback

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  let buf = @buffer.Buffer(capacity=256)
  let mut committed_tx = 0
  let mut rolled_back_tx = 0
  let mut total_ops = 0

  for pop = 0; pop < 4; pop = pop + 1 {
    let s0 = parse_config_json(build_snapshot_json(pop, 0, false))
    let s1 = parse_config_json(build_snapshot_json(pop, 1, false))
    let s2 = parse_config_json(build_snapshot_json(pop, 2, false))
    let bad1 = parse_config_json(build_snapshot_json(pop, 2, true))
    let bad2 = parse_config_json(build_snapshot_json(pop, 3, true))
    let s3 = parse_config_json(build_snapshot_json(pop, 3, false))

    let mut active = s0
    h = hash_tree(h, active)

    let steps : Array[CfgNode] = [s1, bad1, s2, bad2, s3]
    for k = 0; k < steps.length(); k = k + 1 {
      let target = steps[k]
      let ops = compute_diff(active, target)
      h = hash_patch_ops(h, ops)
      let tx = apply_transactional(active, target)
      total_ops = total_ops + tx.forward_ops + tx.rollback_ops
      if tx.committed {
        committed_tx = committed_tx + 1
      } else {
        rolled_back_tx = rolled_back_tx + 1
      }
      active = tx.final_tree
      h = hash_tree(h, active)
      buf.write_uint_le(tx.forward_ops.reinterpret_as_uint())
      buf.write_uint_le(tx.rollback_ops.reinterpret_as_uint())
    }

    // Verify full roundtrip rollback back from s3 -> s0
    let full_diff = compute_diff(s3, s0)
    let back_to_s0 = apply_patch(s3, full_diff)
    if !back_to_s0.equals(s0) {
      abort("reverse config diff failed to reconstruct s0")
    }
    h = hash_patch_ops(h, full_diff)
  }

  if committed_tx != 12 || rolled_back_tx != 8 || total_ops < 40 {
    abort("unexpected config transaction counts")
  }

  let summary = buf.to_bytes()
  for i = 0; i < summary.length(); i = i + 1 {
    h = mix64(h, summary[i].to_uint64())
  }
  mix64(h, total_ops.to_uint64())
}
