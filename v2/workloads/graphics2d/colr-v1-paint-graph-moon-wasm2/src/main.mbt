// ============================================================================
// Exported Benchmark Entrypoint: OpenType COLRv1 Color Glyph Engine
// ============================================================================

pub fn benchmark() -> UInt64 {
  let font = build_colr_font()
  let tile_w = 24
  let tile_h = 24
  let scale_to_em = 1000.0 / tile_w.to_double()
  let canvas = Canvas::new(tile_w, tile_h)
  let stats : EvalStats = {
    nodes_visited: 0,
    glyphs_rasterized: 0,
    composite_ops: 0,
    cycles_caught: 0,
  }

  let mut hash = 14695981039346656037UL
  let glyph_ids = [100, 101, 102, 103, 104, 106, 107]

  for pal = 0; pal < font.palettes.length(); pal = pal + 1 {
    for gi = 0; gi < glyph_ids.length(); gi = gi + 1 {
      let gid = glyph_ids[gi]
      canvas.clear()
      let ctx : EvalCtx = {
        font,
        palette_idx: pal,
        visited: @hashmap.from_array([]),
        stats,
      }
      match font.base_glyphs.get(gid) {
        Some(root_idx) => {
          let clip = font.clip_boxes.get(gid)
          try {
            eval_paint(
              ctx,
              root_idx,
              Affine2x3::identity(),
              canvas,
              None,
              clip,
              scale_to_em,
              0,
            )
          } catch {
            CycleDetected(node) => {
              stats.cycles_caught = stats.cycles_caught + 1
              hash = fnv_mix(hash, node.to_uint64() ^ 0xC1C1EUL)
            }
            DepthExceeded(d) => hash = fnv_mix(hash, d.to_uint64())
            InvalidPaintNode(n) => hash = fnv_mix(hash, n.to_uint64())
            InvalidGlyph(g) => hash = fnv_mix(hash, g.to_uint64())
          }
        }
        None => ()
      }
      hash = canvas.hash(hash)
    }
  }

  hash = fnv_mix(hash, stats.nodes_visited.to_uint64())
  hash = fnv_mix(hash, stats.glyphs_rasterized.to_uint64())
  hash = fnv_mix(hash, stats.composite_ops.to_uint64())
  hash = fnv_mix(hash, stats.cycles_caught.to_uint64())
  hash
}
