fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_f64(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 1024.0).to_int64().reinterpret_as_uint64()
  fnv_u64(h, q)
}

pub fn benchmark() -> UInt64 {
  let layers = build_stage_layers()
  let cache : @hashmap.HashMap[String, HydraRprim] = @hashmap.new()
  let mut h = 14695981039346656037UL

  // Evaluate 6 animation frames with progressive variant switching & fallback error handling
  for step = 0; step < 6; step = step + 1 {
    let t = step.to_double() * 4.5
    let overrides : @hashmap.HashMap[String, String] = @hashmap.new()
    if step >= 2 {
      overrides.set("/World/BayA/Station_1/Bot#lod", "high")
      overrides.set("/World/BayA/Station_2/Rig#span", "narrow")
    }
    if step >= 4 {
      overrides.set("/World/BayA/HeroBot#lod", "low")
      overrides.set("/World/BayA/Station_3/Bot#finish", "weathered")
    }

    let roots = try {
      compose_stage(layers, "root_shot.usda", overrides, t)
    } catch {
      _ => []
    }

    let sync = sync_hydra_delegate(roots, cache)
    h = fnv_u64(h, sync.rprims.length().to_uint64())
    h = fnv_u64(h, sync.total_prims_visited.to_uint64())
    h = fnv_u64(h, sync.inactive_pruned.to_uint64())
    h = fnv_u64(h, sync.dirty_rebuilt.to_uint64())
    h = fnv_u64(h, sync.clean_reused.to_uint64())
    h = fnv_f64(h, sync.scene_bbox.lo.x)
    h = fnv_f64(h, sync.scene_bbox.hi.y)
    h = fnv_f64(h, sync.scene_bbox.hi.z)

    for rp in sync.rprims {
      h = fnv_u64(h, rp.mat_signature)
      h = fnv_u64(h, rp.tri_count.to_uint64())
      h = fnv_f64(h, rp.shaded_energy)
    }
  }

  // Exercise CompositionError exception path cleanly (missing prim reference)
  let bad_test = try {
    let _ = compose_stage(layers, "nonexistent.usda", @hashmap.new(), 0.0)
    1UL
  } catch {
    MissingLayer(_) => 77UL
    _ => 99UL
  }
  fnv_u64(h, bad_test)
}
