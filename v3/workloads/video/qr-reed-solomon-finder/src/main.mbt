///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///| Render a 25x25 QR matrix into a 160x160 video frame with perspective warp + smudges
fn render_warped_qr_frame(
  qr : QrMatrix,
  dst_corners : Array[(Double, Double)],
  frame_idx : Int,
) -> FixedArray[Int] {
  // Inverse homography: image (x, y) -> QR module (u, v)
  let qr_corners = [(0.0, 0.0), (25.0, 0.0), (0.0, 25.0), (25.0, 25.0)]
  let h_inv = solve_homography(dst_corners, qr_corners)
  let img = FixedArray::make(img_w * img_h, 210)
  let rng : Ref[UInt64] = { val: 0x5152434f44450000UL + frame_idx.to_uint64() }

  for y = 0; y < img_h; y = y + 1 {
    for x = 0; x < img_w; x = x + 1 {
      let fx = x.to_double() + 0.5
      let fy = y.to_double() + 0.5
      let w = h_inv[6] * fx + h_inv[7] * fy + h_inv[8]
      let u = (h_inv[0] * fx + h_inv[1] * fy + h_inv[2]) / w
      let v = (h_inv[3] * fx + h_inv[4] * fy + h_inv[5]) / w

      let mut luma = 185 + ((x * 3 + y * 5) % 28)
      if u >= -2.0 && u <= 27.0 && v >= -2.0 && v <= 27.0 {
        if u >= 0.0 && u < 25.0 && v >= 0.0 && v < 25.0 {
          let mc = u.to_int()
          let mr = v.to_int()
          let dark = qr.modules[mr * qr_size + mc] == 1
          luma = if dark { 24 } else { 232 }
        } else {
          // Quiet zone
          luma = 232
        }
      }

      // Sensor noise
      let n = (splitmix64(rng) >> 59).to_int() - 16
      let val = (luma + n).max(0).min(255)
      img[y * img_w + x] = val
    }
  }

  // Inject localized smudge/scratch corrupting a few data modules (tested by RS decoder)
  let sx = (dst_corners[0].0 + dst_corners[3].0) * 0.5
  let sy = (dst_corners[0].1 + dst_corners[3].1) * 0.5
  let scx = sx.to_int() + 10
  let scy = sy.to_int() + 6
  for dy = -2; dy <= 2; dy = dy + 1 {
    for dx = -2; dx <= 2; dx = dx + 1 {
      let px = scx + dx
      let py = scy + dy
      if px >= 0 && px < img_w && py >= 0 && py < img_h {
        img[py * img_w + px] = 235
      }
    }
  }
  img
}

///| Tail-recursive payload checksum accumulator
fn hash_bytes_tail(h : UInt64, data : Bytes, idx : Int) -> UInt64 {
  if idx >= data.length() {
    return h
  }
  hash_bytes_tail(mix64(h, data[idx].to_uint64()), data, idx + 1)
}

///|
pub fn benchmark() -> UInt64 {
  let gf = Gf256::new()
  let messages : Array[Bytes] = [
    b"GLORP-WASM3-QR-2026!",
    b"REED-SOLOMON-GF256",
    b"HOMOGRAPHY-11311-OK",
    b"VIDEO-TRACK-FRAME-04",
  ]
  let warps : Array[Array[(Double, Double)]] = [
    [(22.0, 20.0), (132.0, 24.0), (20.0, 134.0), (134.0, 136.0)],
    [(26.0, 18.0), (138.0, 30.0), (18.0, 132.0), (130.0, 140.0)],
    [(20.0, 28.0), (134.0, 18.0), (28.0, 138.0), (138.0, 130.0)],
    [(24.0, 22.0), (136.0, 26.0), (22.0, 136.0), (136.0, 134.0)],
  ]

  let mut digest = 14695981039346656037UL

  for f = 0; f < messages.length(); f = f + 1 {
    let payload = messages[f]
    let qr = encode_qr_v2m(gf, payload)
    let img = render_warped_qr_frame(qr, warps[f], f)

    let finders = detect_finders(img)
    digest = mix64(digest, finders.length().to_uint64())

    if finders.length() == 3 {
      let tl = finders[0]
      let tr = finders[1]
      let bl = finders[2]
      let align = locate_alignment_center(img, tl, tr, bl)
      let src_pts = [(3.5, 3.5), (21.5, 3.5), (3.5, 21.5), (18.5, 18.5)]
      let dst_pts = [(tl.x, tl.y), (tr.x, tr.y), (bl.x, bl.y), align]
      let h_mat = solve_homography(src_pts, dst_pts)
      let sampled = sample_qr_grid(img, h_mat)
      let (decoded, n_errs) = decode_qr_v2m(gf, sampled)

      digest = mix64(digest, n_errs.to_uint64())
      digest = mix64(digest, decoded.length().to_uint64())
      digest = hash_bytes_tail(digest, decoded, 0)
    }

    // Also run standalone RS torture test with 6 injected byte errors (max correctable = 8)
    let raw = Array::make(28, 0)
    for i = 0; i < payload.length(); i = i + 1 {
      raw[i] = payload[i].to_int()
    }
    let cw = rs_encode(gf, raw, 16)
    cw[1] = cw[1] ^ 0xA5
    cw[7] = cw[7] ^ 0x3C
    cw[14] = cw[14] ^ 0xFF
    cw[22] = cw[22] ^ 0x5A
    cw[31] = cw[31] ^ 0x19
    cw[40] = cw[40] ^ 0x81
    let (fixed, rs_errs) = rs_decode(gf, cw, 16)
    digest = mix64(digest, rs_errs.to_uint64())
    for i = 0; i < payload.length(); i = i + 1 {
      digest = mix64(digest, fixed[i].to_uint64())
    }
  }
  digest
}
