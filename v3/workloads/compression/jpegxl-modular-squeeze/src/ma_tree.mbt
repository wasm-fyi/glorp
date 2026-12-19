// WasmGC Meta-Adaptive (MA) Context Decision Tree Training & Lookup

pub enum MANode {
  Leaf(Int, Int, Int) // predictor_id, offset, ctx_id
  Split(Int, Int, MANode, MANode) // prop_id, threshold (<= goes left, > goes right)
}

pub struct SampleObs {
  props : Array[Int]
  preds : Array[Int] // residual (actual - pred_k) for each predictor k
}

fn eval_best_predictor_cost(samples : Array[SampleObs], indices : Array[Int]) -> (Int, Int, Int) {
  // Returns (best_pred_id, best_offset, quantized_cost)
  let n = indices.length()
  if n == 0 {
    return (0, 0, 0)
  }
  let mut best_pred = 0
  let mut best_cost = 1 << 30
  let hist = Array::make(64, 0)

  for p = 0; p < NUM_PREDICTORS; p = p + 1 {
    for k = 0; k < 64; k = k + 1 {
      hist[k] = 0
    }
    let mut abs_sum = 0
    for i = 0; i < n; i = i + 1 {
      let r = samples[indices[i]].preds[p]
      let u = pack_signed(r)
      let (tok, extra, _) = encode_hybrid_uint(u)
      let t_clamp = if tok < 63 { tok } else { 63 }
      hist[t_clamp] = hist[t_clamp] + 1
      abs_sum = abs_sum + extra * 1024
    }
    // Integer-scaled Shannon entropy proxy: sum(cnt * log2_approx(n / cnt)) + extra_bits
    let mut cost = abs_sum
    for k = 0; k < 64; k = k + 1 {
      let c = hist[k]
      if c > 0 {
        let mut lg = 0
        let mut ratio = (n << 8) / c
        while ratio > 256 {
          ratio = ratio >> 1
          lg = lg + 1024
        }
        lg = lg + ((ratio - 256) * 4)
        cost = cost + c * lg
      }
    }
    if cost < best_cost {
      best_cost = cost
      best_pred = p
    }
  }
  (best_pred, 0, best_cost)
}

fn train_node(
  samples : Array[SampleObs],
  indices : Array[Int],
  depth : Int,
  max_depth : Int,
  next_ctx : Ref[Int],
  max_ctxs : Int,
) -> MANode {
  let (best_pred, best_off, base_cost) = eval_best_predictor_cost(samples, indices)
  if depth >= max_depth || indices.length() < 48 || next_ctx.val >= max_ctxs - 1 {
    let cid = next_ctx.val
    next_ctx.val = cid + 1
    return Leaf(best_pred, best_off, cid)
  }

  let mut best_prop = -1
  let mut best_thresh = 0
  let mut best_gain = 0
  let cand_props : Array[Int] = [0, 1, 2, 3, 6, 7]
  let left_idx : Array[Int] = Array(capacity=indices.length())
  let right_idx : Array[Int] = Array(capacity=indices.length())

  for pi = 0; pi < cand_props.length(); pi = pi + 1 {
    let prop = cand_props[pi]
    // Find min/max for candidate thresholds
    let mut min_v = samples[indices[0]].props[prop]
    let mut max_v = min_v
    for i = 1; i < indices.length(); i = i + 1 {
      let v = samples[indices[i]].props[prop]
      if v < min_v { min_v = v }
      if v > max_v { max_v = v }
    }
    if max_v <= min_v {
      continue
    }
    let thresholds : Array[Int] = if prop <= 1 {
      [min_v, (min_v + max_v) >> 1]
    } else {
      [
        min_v + (max_v - min_v) / 8,
        min_v + (max_v - min_v) / 4,
        (min_v + max_v) >> 1,
      ]
    }
    for ti = 0; ti < thresholds.length(); ti = ti + 1 {
      let th = thresholds[ti]
      left_idx.clear()
      right_idx.clear()
      for i = 0; i < indices.length(); i = i + 1 {
        let idx = indices[i]
        if samples[idx].props[prop] <= th {
          left_idx.push(idx)
        } else {
          right_idx.push(idx)
        }
      }
      if left_idx.length() < 16 || right_idx.length() < 16 {
        continue
      }
      let (_, _, lc) = eval_best_predictor_cost(samples, left_idx)
      let (_, _, rc) = eval_best_predictor_cost(samples, right_idx)
      let gain = base_cost - (lc + rc) - 16384 // split penalty
      if gain > best_gain {
        best_gain = gain
        best_prop = prop
        best_thresh = th
      }
    }
  }

  if best_prop < 0 {
    let cid = next_ctx.val
    next_ctx.val = cid + 1
    return Leaf(best_pred, best_off, cid)
  }

  let l_final : Array[Int] = Array(capacity=indices.length())
  let r_final : Array[Int] = Array(capacity=indices.length())
  for i = 0; i < indices.length(); i = i + 1 {
    let idx = indices[i]
    if samples[idx].props[best_prop] <= best_thresh {
      l_final.push(idx)
    } else {
      r_final.push(idx)
    }
  }
  let left = train_node(samples, l_final, depth + 1, max_depth, next_ctx, max_ctxs)
  let right = train_node(samples, r_final, depth + 1, max_depth, next_ctx, max_ctxs)
  Split(best_prop, best_thresh, left, right)
}

pub fn train_ma_tree(
  planes : Array[Array[Int]],
  w : Int,
  h : Int,
  predictors : Array[(Int, Int, Int, Int, Int, Int) -> Int],
) -> (MANode, Int) {
  let samples : Array[SampleObs] = Array(capacity=2048)
  let stride_step = if w * h > 2048 { 2 } else { 1 }

  for ch = 0; ch < planes.length(); ch = ch + 1 {
    let plane = planes[ch]
    let mut prev_err = 0
    for y = 0; y < h; y = y + stride_step {
      for x = 0; x < w; x = x + stride_step {
        let actual = plane[y * w + x]
        let (west, north, nw, ne, ww, nn) = get_neighbors(plane, w, x, y)
        let props = extract_properties(ch, x, y, w, h, west, north, nw, ww, nn, prev_err)
        let preds = Array::make(NUM_PREDICTORS, 0)
        for k = 0; k < NUM_PREDICTORS; k = k + 1 {
          preds[k] = actual - (predictors[k])(west, north, nw, ne, ww, nn)
        }
        prev_err = preds[5]
        samples.push({ props, preds })
      }
    }
  }

  let indices = Array::makei(samples.length(), fn(i) { i })
  let next_ctx : Ref[Int] = { val: 0 }
  let root = train_node(samples, indices, 0, 4, next_ctx, 16)
  (root, next_ctx.val)
}

pub fn ma_lookup(node : MANode, props : Array[Int]) -> (Int, Int, Int) {
  let mut cur = node
  while true {
    match cur {
      Leaf(pred_id, off, ctx_id) => return (pred_id, off, ctx_id)
      Split(prop_id, thresh, left, right) =>
        if props[prop_id] <= thresh {
          cur = left
        } else {
          cur = right
        }
    }
  }
  (0, 0, 0)
}
