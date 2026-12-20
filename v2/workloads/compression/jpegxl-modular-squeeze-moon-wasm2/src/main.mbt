// Exported Benchmark Entrypoint: JPEG-XL Modular Haar Squeeze + WasmGC MA Tree + rANS

fn fnv_u32(h : UInt, v : UInt) -> UInt {
  (h ^ v) * 16777619U
}

fn encode_and_verify_image(img : Image, seed_h : UInt) -> UInt {
  let mut h = seed_h
  let w = img.w
  let ch_len = w * img.h
  let work_planes = img.clone_planes()

  // 1. Reversible YCoCg-R + Multi-Scale Haar Squeeze
  ycocgr_forward(work_planes, ch_len)
  let steps = squeeze_forward(work_planes, w, img.h, 8)
  let predictors = build_predictor_table()

  // 2. Train WasmGC MA Decision Tree over squeezed Modular planes
  let (ma_root, num_ctxs) = train_ma_tree(work_planes, w, img.h, predictors)

  // 3. Emit hybrid-uint tokens & per-context histograms using trained MA tree
  let total_pixels = work_planes.length() * ch_len
  let tokens : Array[Int] = Array(capacity=total_pixels)
  let ctxs : Array[Int] = Array(capacity=total_pixels)
  let extra_vals : Array[Int] = Array(capacity=total_pixels / 2)
  let hist = Array::makei(num_ctxs, fn(_i) { Array::make(MAX_ALPHA, 0) })

  for ch = 0; ch < work_planes.length(); ch = ch + 1 {
    let plane = work_planes[ch]
    let mut prev_err = 0
    for y = 0; y < img.h; y = y + 1 {
      for x = 0; x < w; x = x + 1 {
        let actual = plane[y * w + x]
        let (west, north, nw, ne, ww, nn) = get_neighbors(plane, w, x, y)
        let props = extract_properties(ch, x, y, w, img.h, west, north, nw, ww, nn, prev_err)
        let (pred_id, off, ctx_id) = ma_lookup(ma_root, props)
        let pred_val = (predictors[pred_id])(west, north, nw, ne, ww, nn) + off
        let resid = actual - pred_val
        prev_err = resid
        let u = pack_signed(resid)
        let (tok, ebits, eval) = encode_hybrid_uint(u)
        let safe_tok = if tok >= MAX_ALPHA { MAX_ALPHA - 1 } else { tok }
        tokens.push(safe_tok)
        ctxs.push(ctx_id)
        if ebits > 0 {
          extra_vals.push(eval)
        }
        hist[ctx_id][safe_tok] = hist[ctx_id][safe_tok] + 1
      }
    }
  }

  // 4. Build normalized rANS alias tables & encode bitstream
  let tables = Array::makei(num_ctxs, fn(c) { build_ans_table(hist[c], MAX_ALPHA) })
  let stream = ans_encode_tokens(tokens, ctxs, extra_vals, tables)

  // Mix compressed size & stream bytes into checksum
  h = fnv_u32(h, stream.bytes.length().reinterpret_as_uint())
  h = fnv_u32(h, stream.final_state)
  h = fnv_u32(h, num_ctxs.reinterpret_as_uint())
  h = fnv_u32(h, steps.length().reinterpret_as_uint())

  // 5. Decode tokens from rANS stream
  let dec_tokens = ans_decode_tokens(stream, ctxs, tables)

  // 6. Reconstruct squeezed planes using decoded tokens + MA tree + spatial predictors
  let dec_planes = Array::makei(3, fn(_i) { Array::make(ch_len, 0) })
  let mut t_idx = 0
  let mut e_idx = 0
  for ch = 0; ch < dec_planes.length(); ch = ch + 1 {
    let plane = dec_planes[ch]
    let mut prev_err = 0
    for y = 0; y < img.h; y = y + 1 {
      for x = 0; x < w; x = x + 1 {
        let (west, north, nw, ne, ww, nn) = get_neighbors(plane, w, x, y)
        let props = extract_properties(ch, x, y, w, img.h, west, north, nw, ww, nn, prev_err)
        let (pred_id, off, _ctx_id) = ma_lookup(ma_root, props)
        let tok = dec_tokens[t_idx]
        t_idx = t_idx + 1
        let ebits = hybrid_extra_bits(tok)
        let eval = if ebits > 0 {
          let v = stream.extra_words[e_idx]
          e_idx = e_idx + 1
          v
        } else {
          0
        }
        let u = decode_hybrid_uint(tok, eval)
        let resid = unpack_signed(u)
        prev_err = resid
        let pred_val = (predictors[pred_id])(west, north, nw, ne, ww, nn) + off
        plane[y * w + x] = pred_val + resid
      }
    }
  }

  // 7. Inverse Multi-Scale Haar Squeeze + Inverse YCoCg-R
  squeeze_inverse(dec_planes, w, steps)
  ycocgr_inverse(dec_planes, ch_len)

  // 8. Bit-exact lossless verification against original RGB planes
  for ch = 0; ch < 3; ch = ch + 1 {
    let orig = img.channels[ch]
    let got = dec_planes[ch]
    for i = 0; i < ch_len; i = i + 1 {
      if orig[i] != got[i] {
        return 0xDEAD0000U ^ (ch * 65536 + i).reinterpret_as_uint()
      }
      if (i & 7) == 0 {
        h = fnv_u32(h, got[i].reinterpret_as_uint())
      }
    }
  }
  h
}

pub fn benchmark() -> UInt {
  let mut h = 2166136261U
  let img0 = generate_test_image(64, 64, 0, 0xA1B2_C3D4_0001_0001UL)
  let img1 = generate_test_image(80, 48, 1, 0xA1B2_C3D4_0002_0002UL)
  let img2 = generate_test_image(48, 64, 2, 0xA1B2_C3D4_0003_0003UL)

  h = encode_and_verify_image(img0, h)
  h = encode_and_verify_image(img1, h)
  h = encode_and_verify_image(img2, h)
  h
}
