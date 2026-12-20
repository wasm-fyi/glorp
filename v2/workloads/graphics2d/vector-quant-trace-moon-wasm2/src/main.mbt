// Benchmark Entrypoint: Potrace Optimal Polygon + Cubic Bezier Bitmap Tracer

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

fn qf(v : Double, scale : Double) -> UInt64 {
  (v * scale).round().to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let bitmaps = build_bitmap_corpus()
  let mut h : UInt64 = 0xcbf29ce484222325UL

  for b_idx = 0; b_idx < bitmaps.length(); b_idx = b_idx + 1 {
    let bm = bitmaps[b_idx]
    let raw_area = bm.total_black_area()
    let paths = decompose_bitmap(bm, 4)
    if paths.length() == 0 {
      abort("no contour paths extracted")
    }

    h = mix64(h, b_idx.to_uint64())
    h = mix64(h, raw_area.to_uint64())
    h = mix64(h, paths.length().to_uint64())

    let mut total_signed_area = 0.0
    let mut total_corners = 0
    let mut total_beziers = 0

    for p_idx = 0; p_idx < paths.length(); p_idx = p_idx + 1 {
      let raw = paths[p_idx]
      let poly = build_optimal_polygon(raw)
      let curve = trace_smooth_beziers(raw, poly, 1.0)

      total_signed_area = total_signed_area + raw.sign.to_double() * curve.signed_area
      h = mix64(h, raw.pts.length().to_uint64())
      h = mix64(h, poly.seg_count.to_uint64())
      h = mix64(h, qf(poly.total_penalty, 1000.0))
      h = mix64(h, qf(curve.signed_area, 100.0))
      h = mix64(h, qf(curve.arc_length, 100.0))

      for s_idx = 0; s_idx < curve.segs.length(); s_idx = s_idx + 1 {
        match curve.segs[s_idx] {
          Corner(v, e) => {
            total_corners = total_corners + 1
            h = mix64(h, 1UL)
            h = mix64(h, qf(v.x, 100.0))
            h = mix64(h, qf(v.y, 100.0))
            h = mix64(h, qf(e.x, 100.0))
          }
          Bezier(c1, c2, e) => {
            total_beziers = total_beziers + 1
            h = mix64(h, 2UL)
            h = mix64(h, qf(c1.x, 100.0))
            h = mix64(h, qf(c1.y, 100.0))
            h = mix64(h, qf(c2.x, 100.0))
            h = mix64(h, qf(c2.y, 100.0))
            h = mix64(h, qf(e.x, 100.0))
          }
        }
      }
    }

    h = mix64(h, total_corners.to_uint64())
    h = mix64(h, total_beziers.to_uint64())
    h = mix64(h, qf(total_signed_area, 100.0))
  }
  h
}
