pub struct HydraRprim {
  path : String
  world_bbox : BBox3
  material_path : String
  shaded_energy : Double
  opinion_count : Int
  tri_count : Int
  mat_signature : UInt64
}

pub struct HydraSyncResult {
  rprims : Array[HydraRprim]
  total_prims_visited : Int
  inactive_pruned : Int
  dirty_rebuilt : Int
  clean_reused : Int
  scene_bbox : BBox3
}

fn hash_str(h0 : UInt64, s : String) -> UInt64 {
  let mut h = h0
  for ch in s {
    h = (h ^ ch.to_int().to_uint64()) * 1099511628211UL
  }
  h
}

fn compute_mesh_bbox_and_tris(prim : ComposedPrim) -> (BBox3, Int) {
  let half = match prim.attrs.get("extent_half") {
    Some(VVec3(v)) => v
    _ => Vec3::new(0.5, 0.5, 0.5)
  }
  let subdiv = match prim.attrs.get("subdiv_level") {
    Some(VInt(s)) => s
    _ => 1
  }
  let tris = 12 * (1 << (subdiv * 2))

  let mut bb = BBox3::empty()
  for sx = -1; sx <= 1; sx = sx + 2 {
    for sy = -1; sy <= 1; sy = sy + 2 {
      for sz = -1; sz <= 1; sz = sz + 2 {
        let lp = Vec3::new(
          sx.to_double() * half.x,
          sy.to_double() * half.y,
          sz.to_double() * half.z,
        )
        bb = bb.expand(prim.world_xform.transform_point(lp))
      }
    }
  }
  (bb, tris)
}

fn compute_rprim_sig(prim : ComposedPrim, bb : BBox3, mat_path : String, shaded : Double) -> UInt64 {
  let mut h = 14695981039346656037UL
  h = hash_str(h, prim.path)
  h = hash_str(h, mat_path)
  h = (h ^ prim.opinion_count.to_uint64()) * 1099511628211UL
  h = (h ^ (bb.lo.x * 1000.0).to_int64().reinterpret_as_uint64()) * 1099511628211UL
  h = (h ^ (bb.hi.y * 1000.0).to_int64().reinterpret_as_uint64()) * 1099511628211UL
  h = (h ^ (shaded * 10000.0).to_int64().reinterpret_as_uint64()) * 1099511628211UL
  h
}

pub fn sync_hydra_delegate(
  roots : Array[ComposedPrim],
  prev_cache : @hashmap.HashMap[String, HydraRprim],
) -> HydraSyncResult {
  let rprims : Array[HydraRprim] = []
  let mut visited = 0
  let mut pruned = 0
  let mut rebuilt = 0
  let mut reused = 0
  let mut scene_bb = BBox3::empty()

  fn visit(prim : ComposedPrim) -> Unit {
    visited = visited + 1
    if !prim.active {
      pruned = pruned + 1
      return
    }
    if prim.type_name == "Mesh" {
      let (bb, tris) = compute_mesh_bbox_and_tris(prim)
      let (mat_path, shaded) = match prim.effective_material {
        Some(m) => {
          let lum = m.diffuse.x * 0.2126 + m.diffuse.y * 0.7152 + m.diffuse.z * 0.0722
          (m.path, lum * (1.0 - m.roughness * 0.35 + m.metallic * 0.45))
        }
        None => ("<none>", 0.25)
      }
      let sig = compute_rprim_sig(prim, bb, mat_path, shaded)
      match prev_cache.get(prim.path) {
        Some(old) => {
          if old.mat_signature == sig {
            reused = reused + 1
          } else {
            rebuilt = rebuilt + 1
          }
        }
        None => rebuilt = rebuilt + 1
      }
      let rp : HydraRprim = {
        path: prim.path,
        world_bbox: bb,
        material_path: mat_path,
        shaded_energy: shaded,
        opinion_count: prim.opinion_count,
        tri_count: tris,
        mat_signature: sig,
      }
      rprims.push(rp)
      scene_bb = scene_bb.merge(bb)
    }
    for c in prim.children {
      visit(c)
    }
  }

  for r in roots {
    visit(r)
  }

  prev_cache.clear()
  for rp in rprims {
    prev_cache.set(rp.path, rp)
  }

  {
    rprims,
    total_prims_visited: visited,
    inactive_pruned: pruned,
    dirty_rebuilt: rebuilt,
    clean_reused: reused,
    scene_bbox: scene_bb,
  }
}
