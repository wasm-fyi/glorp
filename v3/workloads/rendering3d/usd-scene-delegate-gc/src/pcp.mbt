pub suberror CompositionError {
  MissingLayer(String)
  MissingPrim(String)
  CycleDetected(String)
}

pub struct MaterialResolved {
  path : String
  diffuse : Vec3
  roughness : Double
  metallic : Double
  strength : BindStrength
}

pub struct ComposedPrim {
  path : String
  name : String
  type_name : String
  active : Bool
  opinion_count : Int
  attrs : @hashmap.HashMap[String, AttrValue]
  direct_binding : (String, BindStrength)?
  effective_material : MaterialResolved?
  local_xform : Mat4
  world_xform : Mat4
  children : Array[ComposedPrim]
}

fn find_child_spec(specs : Array[PrimSpec], name : String) -> PrimSpec? {
  for s in specs {
    if s.name == name {
      return Some(s)
    }
  }
  None
}

fn split_path(p : String) -> Array[String] {
  let parts : Array[String] = []
  let sb = StringBuilder::new()
  for ch in p {
    if ch == '/' {
      let s = sb.to_string()
      if s.length() > 0 {
        parts.push(s)
        sb.reset()
      }
    } else {
      sb.write_char(ch)
    }
  }
  let tail = sb.to_string()
  if tail.length() > 0 {
    parts.push(tail)
  }
  parts
}

fn lookup_prim_in_layer(layer : SdfLayer, path : String) -> PrimSpec? {
  let parts = split_path(path)
  if parts.length() == 0 {
    return None
  }
  let mut cur_list = layer.root_prims
  let mut found : PrimSpec? = None
  for seg in parts {
    match find_child_spec(cur_list, seg) {
      Some(s) => {
        found = Some(s)
        cur_list = s.children
      }
      None => return None
    }
  }
  found
}

// Tail-recursive layer stack collector (strongest to weakest)
fn collect_sublayers(
  layers : @hashmap.HashMap[String, SdfLayer],
  queue : Array[String],
  idx : Int,
  visited : @hashmap.HashMap[String, Bool],
  out : Array[SdfLayer],
) -> Unit raise CompositionError {
  if idx >= queue.length() {
    return
  }
  let lid = queue[idx]
  if !visited.contains(lid) {
    visited.set(lid, true)
    match layers.get(lid) {
      Some(l) => {
        out.push(l)
        for sub in l.sublayers {
          queue.push(sub)
        }
      }
      None => raise MissingLayer(lid)
    }
  }
  collect_sublayers(layers, queue, idx + 1, visited, out)
}

// Collect opinions ordered by LIVRPS:
// Local (strong->weak sublayers) -> Inherits -> VariantSets -> References/Payloads
fn gather_opinions(
  layers : @hashmap.HashMap[String, SdfLayer],
  layer_stack : Array[SdfLayer],
  prim_specs : Array[PrimSpec],
  variant_overrides : @hashmap.HashMap[String, String],
  prim_path : String,
  depth : Int,
) -> Array[PrimSpec] raise CompositionError {
  if depth > 16 {
    raise CycleDetected(prim_path)
  }
  let ordered : Array[PrimSpec] = []
  let active_variants : @hashmap.HashMap[String, String] = @hashmap.new()

  // 1. Local opinions + record local variant selections
  for sp in prim_specs {
    ordered.push(sp)
    for vs in sp.variant_selections {
      if !active_variants.contains(vs.0) {
        active_variants.set(vs.0, vs.1)
      }
    }
  }

  // Apply runtime stage variant overrides (e.g. "/World/BayA/HeroBot#lod" -> "low")
  for sp in prim_specs {
    for vset in sp.variant_sets {
      let key = prim_path + "#" + vset.set_name
      match variant_overrides.get(key) {
        Some(sel) => active_variants.set(vset.set_name, sel)
        None => ()
      }
    }
  }

  // 2. VariantSet opinions (evaluated on local specs, strongest-first)
  for sp in prim_specs {
    for vset in sp.variant_sets {
      match active_variants.get(vset.set_name) {
        Some(sel_name) => {
          for br in vset.branches {
            if br.name == sel_name {
              ordered.push(br.spec)
              // Variant branch can itself pick nested variants
              for vs2 in br.spec.variant_selections {
                if !active_variants.contains(vs2.0) {
                  active_variants.set(vs2.0, vs2.1)
                }
              }
            }
          }
        }
        None => ()
      }
    }
  }

  // 3. Inherits opinions (class prims in layer_stack)
  for sp in prim_specs {
    for inh_path in sp.inherits {
      for lyr in layer_stack {
        match lookup_prim_in_layer(lyr, inh_path) {
          Some(class_spec) => ordered.push(class_spec)
          None => ()
        }
      }
    }
  }

  // 4. References & Payloads (introduce target layer's prim opinions + its variants & inherits!)
  for sp in prim_specs {
    for arc in sp.references {
      match layers.get(arc.target_layer) {
        Some(t_layer) => {
          match lookup_prim_in_layer(t_layer, arc.target_path) {
            Some(target_spec) => {
              let target_stack = [t_layer]
              let sub_ops = gather_opinions(
                layers,
                target_stack,
                [target_spec],
                variant_overrides,
                prim_path,
                depth + 1,
              )
              for so in sub_ops {
                ordered.push(so)
              }
            }
            None => raise MissingPrim(arc.target_layer + ":" + arc.target_path)
          }
        }
        None => raise MissingLayer(arc.target_layer)
      }
    }
  }

  ordered
}

fn eval_vec3_attr(attrs : @hashmap.HashMap[String, AttrValue], key : String, frame_time : Double, def_val : Vec3) -> Vec3 {
  match attrs.get(key) {
    Some(VVec3(v)) => v
    Some(VTimeSamples(samples)) => {
      if samples.length() == 0 {
        return def_val
      }
      if frame_time <= samples[0].0 {
        return samples[0].1
      }
      let n = samples.length()
      if frame_time >= samples[n - 1].0 {
        return samples[n - 1].1
      }
      for i = 0; i < n - 1; i = i + 1 {
        let (t0, v0) = samples[i]
        let (t1, v1) = samples[i + 1]
        if frame_time >= t0 && frame_time <= t1 {
          let u = (frame_time - t0) / (t1 - t0)
          return Vec3::new(
            v0.x + (v1.x - v0.x) * u,
            v0.y + (v1.y - v0.y) * u,
            v0.z + (v1.z - v0.z) * u,
          )
        }
      }
      samples[0].1
    }
    _ => def_val
  }
}

fn eval_double_attr(attrs : @hashmap.HashMap[String, AttrValue], key : String, def_val : Double) -> Double {
  match attrs.get(key) {
    Some(VFloat(v)) => v
    _ => def_val
  }
}

fn compose_subtree(
  layers : @hashmap.HashMap[String, SdfLayer],
  layer_stack : Array[SdfLayer],
  prim_name : String,
  prim_path : String,
  local_specs : Array[PrimSpec],
  variant_overrides : @hashmap.HashMap[String, String],
  parent_world : Mat4,
  frame_time : Double,
) -> ComposedPrim raise CompositionError {
  let ops = gather_opinions(layers, layer_stack, local_specs, variant_overrides, prim_path, 0)

  let mut type_name = ""
  let mut active = true
  let mut active_set = false
  let mut direct_binding : (String, BindStrength)? = None
  let attrs : @hashmap.HashMap[String, AttrValue] = @hashmap.new()

  // Child name -> ordered specs from all opinions (strongest to weakest)
  let child_order : Array[String] = []
  let child_map : @hashmap.HashMap[String, Array[PrimSpec]] = @hashmap.new()

  for op in ops {
    if type_name == "" && op.type_name != "" {
      type_name = op.type_name
    }
    if !active_set {
      match op.active {
        Some(a) => {
          active = a
          active_set = true
        }
        None => ()
      }
    }
    match direct_binding {
      None => {
        match op.mat_binding {
          Some(b) => direct_binding = Some(b)
          None => ()
        }
      }
      Some(_) => ()
    }
    for kv in op.attrs {
      if !attrs.contains(kv.0) {
        attrs.set(kv.0, kv.1)
      }
    }
    for ch in op.children {
      match child_map.get(ch.name) {
        Some(arr) => arr.push(ch)
        None => {
          child_order.push(ch.name)
          child_map.set(ch.name, [ch])
        }
      }
    }
  }

  let tr = eval_vec3_attr(attrs, "xformOp:translate", frame_time, Vec3::new(0.0, 0.0, 0.0))
  let rot_y = eval_double_attr(attrs, "xformOp:rotateY", 0.0)
  let sc = eval_vec3_attr(attrs, "xformOp:scale", frame_time, Vec3::new(1.0, 1.0, 1.0))
  let local_xform = Mat4::trs(tr, rot_y, sc)
  let world_xform = parent_world.mul(local_xform)

  let composed_children : Array[ComposedPrim] = []
  if active {
    for cname in child_order {
      match child_map.get(cname) {
        Some(cspecs) => {
          let cpath = prim_path + "/" + cname
          let cprim = compose_subtree(
            layers,
            layer_stack,
            cname,
            cpath,
            cspecs,
            variant_overrides,
            world_xform,
            frame_time,
          )
          composed_children.push(cprim)
        }
        None => ()
      }
    }
  }

  {
    path: prim_path,
    name: prim_name,
    type_name,
    active,
    opinion_count: ops.length(),
    attrs,
    direct_binding,
    effective_material: None,
    local_xform,
    world_xform,
    children: composed_children,
  }
}

fn index_materials(prim : ComposedPrim, mat_map : @hashmap.HashMap[String, MaterialResolved]) -> Unit {
  if prim.type_name == "Material" {
    let diff = eval_vec3_attr(prim.attrs, "inputs:diffuseColor", 0.0, Vec3::new(0.5, 0.5, 0.5))
    let rough = eval_double_attr(prim.attrs, "inputs:roughness", 0.5)
    let metal = eval_double_attr(prim.attrs, "inputs:metallic", 0.0)
    mat_map.set(prim.path, {
      path: prim.path,
      diffuse: diff,
      roughness: rough,
      metallic: metal,
      strength: FallbackWeaker,
    })
  }
  for c in prim.children {
    index_materials(c, mat_map)
  }
}

// Resolve inherited material bindings honoring StrongerThanDescendants vs WeakerThanDescendants
fn resolve_materials_pass(
  prim : ComposedPrim,
  inherited : MaterialResolved?,
  mat_map : @hashmap.HashMap[String, MaterialResolved],
) -> ComposedPrim {
  let mut chosen = inherited
  let parent_is_stronger = match inherited {
    Some(m) => m.strength == StrongerThanDescendants
    None => false
  }
  if !parent_is_stronger {
    match prim.direct_binding {
      Some((mpath, strength)) => {
        match mat_map.get(mpath) {
          Some(m) => chosen = Some({ ..m, strength })
          None => ()
        }
      }
      None => ()
    }
  }

  let new_children : Array[ComposedPrim] = []
  for c in prim.children {
    new_children.push(resolve_materials_pass(c, chosen, mat_map))
  }
  { ..prim, effective_material: chosen, children: new_children }
}

pub fn compose_stage(
  layers : @hashmap.HashMap[String, SdfLayer],
  root_layer_id : String,
  variant_overrides : @hashmap.HashMap[String, String],
  frame_time : Double,
) -> Array[ComposedPrim] raise CompositionError {
  let stack : Array[SdfLayer] = []
  let visited : @hashmap.HashMap[String, Bool] = @hashmap.new()
  collect_sublayers(layers, [root_layer_id], 0, visited, stack)

  let root_order : Array[String] = []
  let root_map : @hashmap.HashMap[String, Array[PrimSpec]] = @hashmap.new()
  for lyr in stack {
    for p in lyr.root_prims {
      if p.specifier == Class {
        continue
      }
      match root_map.get(p.name) {
        Some(arr) => arr.push(p)
        None => {
          root_order.push(p.name)
          root_map.set(p.name, [p])
        }
      }
    }
  }

  let raw_roots : Array[ComposedPrim] = []
  for rname in root_order {
    match root_map.get(rname) {
      Some(specs) => {
        raw_roots.push(
          compose_subtree(
            layers,
            stack,
            rname,
            "/" + rname,
            specs,
            variant_overrides,
            Mat4::identity(),
            frame_time,
          ),
        )
      }
      None => ()
    }
  }

  let mat_map : @hashmap.HashMap[String, MaterialResolved] = @hashmap.new()
  for r in raw_roots {
    index_materials(r, mat_map)
  }

  let resolved_roots : Array[ComposedPrim] = []
  for r in raw_roots {
    resolved_roots.push(resolve_materials_pass(r, None, mat_map))
  }
  resolved_roots
}
