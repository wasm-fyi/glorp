// Benchmark Entrypoint: Full SVG DOM + CSS Specificity Selector Cascade on WasmGC

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

fn quant_f64(v : Double, scale : Double) -> UInt64 {
  (v * scale).round().to_int64().reinterpret_as_uint64()
}

fn hash_paint(h_in : UInt64, p : PaintVal) -> UInt64 {
  let mut h = mix64(h_in, p.kind.to_uint64())
  h = mix64(h, p.r.to_uint64())
  h = mix64(h, p.g.to_uint64())
  h = mix64(h, p.b.to_uint64())
  mix64(h, p.a.to_uint64())
}

fn hash_computed_tree(
  node : ComputedNode,
  h_in : UInt64,
  count : Ref[Int],
  shadow_count : Ref[Int],
) -> UInt64 {
  count.val = count.val + 1
  if node.is_shadow {
    shadow_count.val = shadow_count.val + 1
  }
  let mut h = mix64(h_in, node.tag.length().to_uint64())
  h = mix64(h, if node.is_shadow { 1UL } else { 0UL })
  h = hash_paint(h, node.style.fill)
  h = hash_paint(h, node.style.stroke)
  h = hash_paint(h, node.style.color)
  h = mix64(h, quant_f64(node.style.fill_opacity, 1000.0))
  h = mix64(h, quant_f64(node.style.stroke_width, 1000.0))
  h = mix64(h, quant_f64(node.style.opacity, 1000.0))
  h = mix64(h, quant_f64(node.style.font_size, 100.0))
  h = mix64(h, node.style.fill_rule.to_uint64())
  h = mix64(h, node.style.stroke_linecap.to_uint64())
  h = mix64(h, node.style.stroke_linejoin.to_uint64())
  h = mix64(h, node.style.stroke_dasharray_count.to_uint64())
  h = mix64(h, quant_f64(node.world_transform.a, 10000.0))
  h = mix64(h, quant_f64(node.world_transform.b, 10000.0))
  h = mix64(h, quant_f64(node.world_transform.e, 1000.0))
  h = mix64(h, quant_f64(node.world_transform.f, 1000.0))
  if node.bbox.valid {
    h = mix64(h, quant_f64(node.bbox.min_x, 100.0))
    h = mix64(h, quant_f64(node.bbox.min_y, 100.0))
    h = mix64(h, quant_f64(node.bbox.max_x, 100.0))
    h = mix64(h, quant_f64(node.bbox.max_y, 100.0))
  }
  for i = 0; i < node.children.length(); i = i + 1 {
    h = hash_computed_tree(node.children[i], h, count, shadow_count)
  }
  h
}

pub fn benchmark() -> UInt64 {
  let scenes = get_svg_scenes()
  let mut h : UInt64 = 0xcbf29ce484222325UL
  let buf = Buffer(capacity=512)

  for round = 0; round < 6; round = round + 1 {
    for s_idx = 0; s_idx < scenes.length(); s_idx = s_idx + 1 {
      let doc = parse_svg(scenes[s_idx])
      match build_computed_tree(doc) {
        None => abort("missing svg root")
        Some(tree) => {
          let node_cnt : Ref[Int] = { val: 0 }
          let shadow_cnt : Ref[Int] = { val: 0 }
          h = hash_computed_tree(tree, h, node_cnt, shadow_cnt)
          h = mix64(h, node_cnt.val.to_uint64())
          h = mix64(h, shadow_cnt.val.to_uint64())
          if round == 0 {
            buf.write_int_le(node_cnt.val)
            buf.write_int_le(shadow_cnt.val)
          }
          // Sanity check: shadow trees must have been instantiated
          if shadow_cnt.val == 0 || node_cnt.val < 6 {
            abort("expected non-empty shadow tree expansion")
          }
        }
      }
    }
  }

  let bytes = buf.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    h = mix64(h, bytes[i].to_uint64())
  }
  h
}
