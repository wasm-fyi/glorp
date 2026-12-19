// Benchmark Entrypoint: AprilTag 36h11 Adaptive Quad + Homography Decoder (Wasm 3.0 GC)

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

fn qf(v : Double, scale : Double) -> UInt64 {
  (v * scale).round().to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let dict = build_tag36h11_dict()
  let frames = build_test_frames(dict)

  let mut h = 0xcbf29ce484222325UL
  let mut total_decoded = 0

  for f_idx = 0; f_idx < frames.length(); f_idx = f_idx + 1 {
    let frame = frames[f_idx]
    let thresh = adaptive_threshold(frame)
    let uf = build_components(frame.w, frame.h, thresh)
    let clusters = extract_clusters(frame, thresh, uf)

    h = mix64(h, f_idx.to_uint64())
    h = mix64(h, clusters.length().to_uint64())

    let decoded : Array[DecodedTag] = []
    for c_idx = 0; c_idx < clusters.length(); c_idx = c_idx + 1 {
      let (q_ok, quad) = fit_quad_to_cluster(clusters[c_idx], frame.w, frame.h)
      if !q_ok { continue }
      let (d_ok, tag) = sample_and_decode_quad(frame, quad, dict)
      if !d_ok { continue }

      // Deduplicate detections of the same tag ID within the same frame
      let mut dup = false
      for prev = 0; prev < decoded.length(); prev = prev + 1 {
        if decoded[prev].id == tag.id {
          dup = true
          break
        }
      }
      if !dup {
        decoded.push(tag)
      }
    }

    // Sort decoded tags by ID for canonical checksum stability
    for i = 1; i < decoded.length(); i = i + 1 {
      let key = decoded[i]
      let mut j = i - 1
      while j >= 0 && decoded[j].id > key.id {
        decoded[j + 1] = decoded[j]
        j = j - 1
      }
      decoded[j + 1] = key
    }

    h = mix64(h, decoded.length().to_uint64())
    total_decoded = total_decoded + decoded.length()

    for d_idx = 0; d_idx < decoded.length(); d_idx = d_idx + 1 {
      let t = decoded[d_idx]
      h = mix64(h, t.id.to_uint64())
      h = mix64(h, t.rotation.to_uint64())
      h = mix64(h, t.hamming.to_uint64())
      h = mix64(h, qf(t.quad.area, 100.0))
      h = mix64(h, qf(t.margin, 100.0))
      for k = 0; k < 4; k = k + 1 {
        h = mix64(h, qf(t.quad.corners[k].x, 100.0))
        h = mix64(h, qf(t.quad.corners[k].y, 100.0))
      }
      for k = 0; k < 9; k = k + 1 {
        h = mix64(h, qf(t.hom.h[k], 1000.0))
      }
    }
  }

  h = mix64(h, total_decoded.to_uint64())
  h
}
