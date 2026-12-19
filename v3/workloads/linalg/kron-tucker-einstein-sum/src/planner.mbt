// Einstein summation expression parser and dynamic-programming / priority-queue
// pairwise contraction tree optimizer.

pub enum PlanNode {
  Leaf(Int, Array[Int]) // tensor_id, axis_label_ids
  Contract(PlanNode, PlanNode, Array[Int], Int64, Int64) // left, right, out_labels, total_flops, step_flops
}

pub struct EinsumSpec {
  input_labels : Array[Array[Int]]
  output_labels : Array[Int]
  dim_sizes : Array[Int] // indexed by label_id
  num_labels : Int
}

fn char_to_label_id(
  ch : Char,
  map : @hashmap.HashMap[Char, Int],
  dims : Array[Int],
  dim_lookup : @hashmap.HashMap[Char, Int],
) -> Int {
  match map.get(ch) {
    Some(id) => id
    None => {
      let id = dims.length()
      map[ch] = id
      let d = match dim_lookup.get(ch) {
        Some(v) => v
        None => 4
      }
      dims.push(d)
      id
    }
  }
}

/// Parses an Einstein summation string like "pqrs,ip,jq,kr,ls->ijkl"
/// using a map of character -> dimension size.
pub fn parse_einsum(
  expr : String,
  dim_lookup : @hashmap.HashMap[Char, Int],
) -> EinsumSpec {
  let label_map : @hashmap.HashMap[Char, Int] = @hashmap.new()
  let dim_sizes : Array[Int] = []
  let input_labels : Array[Array[Int]] = []
  let output_labels : Array[Int] = []

  let mut current : Array[Int] = []
  let mut in_output = false
  let chars = expr.to_array()
  let n = chars.length()
  let mut i = 0
  while i < n {
    let c = chars[i]
    if c == ',' {
      input_labels.push(current)
      current = []
      i = i + 1
    } else if c == '-' && i + 1 < n && chars[i + 1] == '>' {
      input_labels.push(current)
      current = []
      in_output = true
      i = i + 2
    } else if c == ' ' {
      i = i + 1
    } else {
      let id = char_to_label_id(c, label_map, dim_sizes, dim_lookup)
      if in_output {
        output_labels.push(id)
      } else {
        current.push(id)
      }
      i = i + 1
    }
  }
  if !in_output {
    input_labels.push(current)
  }

  { input_labels, output_labels, dim_sizes, num_labels: dim_sizes.length() }
}

/// Bitmask helpers (supports up to 30 distinct index labels).
pub fn labels_to_mask(labels : Array[Int]) -> Int {
  let mut m = 0
  for i = 0; i < labels.length(); i = i + 1 {
    m = m | (1 << labels[i])
  }
  m
}

pub fn mask_to_labels(mask : Int, num_labels : Int) -> Array[Int] {
  let out : Array[Int] = []
  for id = 0; id < num_labels; id = id + 1 {
    if (mask & (1 << id)) != 0 {
      out.push(id)
    }
  }
  out
}

pub fn mask_size_product(mask : Int, dim_sizes : Array[Int]) -> Int64 {
  let mut prod = 1L
  for id = 0; id < dim_sizes.length(); id = id + 1 {
    if (mask & (1 << id)) != 0 {
      prod = prod * dim_sizes[id].to_int64()
    }
  }
  prod
}

/// Computes the exact pairwise FLOP cost and resulting index bitmask
/// for contracting two intermediate tensors with label masks `m1` and `m2`,
/// given `keep_mask` (indices needed by output or remaining tensors).
pub fn pair_contraction_cost(
  m1 : Int,
  m2 : Int,
  keep_mask : Int,
  dim_sizes : Array[Int],
) -> (Int, Int64) {
  let union_mask = m1 | m2
  let out_mask = union_mask & keep_mask
  let flops = 2L * mask_size_product(union_mask, dim_sizes)
  (out_mask, flops)
}

/// Computes naive left-to-right sequential contraction FLOP cost for comparison.
pub fn naive_left_to_right_flops(spec : EinsumSpec) -> Int64 {
  let k = spec.input_labels.length()
  let out_mask = labels_to_mask(spec.output_labels)
  let masks : Array[Int] = Array::make(k, 0)
  for i = 0; i < k; i = i + 1 {
    masks[i] = labels_to_mask(spec.input_labels[i])
  }
  let mut acc_mask = masks[0]
  let mut total = 0L
  for step = 1; step < k; step = step + 1 {
    let mut rem_mask = out_mask
    for j = step + 1; j < k; j = j + 1 {
      rem_mask = rem_mask | masks[j]
    }
    let (next_mask, flops) = pair_contraction_cost(
      acc_mask,
      masks[step],
      rem_mask,
      spec.dim_sizes,
    )
    acc_mask = next_mask
    total = total + flops
  }
  total
}

/// Exact DP subset optimizer over all 2^K subsets of input tensors (for K <= 12).
/// Finds the globally minimum-FLOP binary contraction tree.
pub fn plan_optimal_dp(spec : EinsumSpec) -> PlanNode {
  let k = spec.input_labels.length()
  let full_mask = (1 << k) - 1
  let out_mask = labels_to_mask(spec.output_labels)
  let leaf_masks : Array[Int] = Array::make(k, 0)
  for i = 0; i < k; i = i + 1 {
    leaf_masks[i] = labels_to_mask(spec.input_labels[i])
  }

  let num_subsets = 1 << k
  let best_cost : Array[Int64] = Array::make(num_subsets, -1L)
  let best_mask : Array[Int] = Array::make(num_subsets, 0)
  let best_node : Array[PlanNode?] = Array::make(num_subsets, None)

  // Base cases: single-tensor leaves
  for i = 0; i < k; i = i + 1 {
    let s = 1 << i
    best_cost[s] = 0L
    best_mask[s] = leaf_masks[i]
    best_node[s] = Some(PlanNode::Leaf(i, spec.input_labels[i]))
  }

  // Compute needed-indices mask outside each subset S
  let outer_keep : Array[Int] = Array::make(num_subsets, out_mask)
  for s = 1; s < num_subsets; s = s + 1 {
    let mut keep = out_mask
    for i = 0; i < k; i = i + 1 {
      if (s & (1 << i)) == 0 {
        keep = keep | leaf_masks[i]
      }
    }
    outer_keep[s] = keep
  }

  // Iterate subset cardinality from 2 to K
  for pop = 2; pop <= k; pop = pop + 1 {
    for s = 1; s < num_subsets; s = s + 1 {
      // Count bits in s
      let mut cnt = 0
      for b = 0; b < k; b = b + 1 {
        if (s & (1 << b)) != 0 {
          cnt = cnt + 1
        }
      }
      if cnt != pop {
        continue
      }
      let keep = outer_keep[s]
      let mut min_flops = 0x7FFFFFFFFFFFFFFFL
      let mut chosen_out_mask = 0
      let mut chosen_step_flops = 0L
      let mut chosen_left = 0
      let mut chosen_right = 0

      // Enumerate proper non-empty subsets a of s (with lowest bit of s fixed in a to avoid duplicates)
      let lsb = s & -s
      let mut sub = (s - 1) & s
      while sub > 0 {
        if (sub & lsb) != 0 {
          let other = s ^ sub
          let (res_mask, step_flops) = pair_contraction_cost(
            best_mask[sub],
            best_mask[other],
            keep,
            spec.dim_sizes,
          )
          let total = best_cost[sub] + best_cost[other] + step_flops
          if total < min_flops {
            min_flops = total
            chosen_out_mask = res_mask
            chosen_step_flops = step_flops
            chosen_left = sub
            chosen_right = other
          }
        }
        sub = (sub - 1) & s
      }

      best_cost[s] = min_flops
      best_mask[s] = chosen_out_mask
      let ln = best_node[chosen_left].unwrap()
      let rn = best_node[chosen_right].unwrap()
      let out_lbls = if s == full_mask {
        spec.output_labels.copy()
      } else {
        mask_to_labels(chosen_out_mask, spec.num_labels)
      }
      best_node[s] = Some(
        PlanNode::Contract(ln, rn, out_lbls, min_flops, chosen_step_flops),
      )
    }
  }

  best_node[full_mask].unwrap()
}

struct GreedyPair {
  neg_cost : Int64 // negative cost for max-heap PriorityQueue -> min-heap behavior
  i : Int
  j : Int
  gen_i : Int
  gen_j : Int
}

impl Eq for GreedyPair with equal(self, other) {
  self.neg_cost == other.neg_cost && self.i == other.i && self.j == other.j
}

impl Compare for GreedyPair with compare(self, other) {
  if self.neg_cost < other.neg_cost {
    -1
  } else if self.neg_cost > other.neg_cost {
    1
  } else if self.i != other.i {
    other.i - self.i
  } else {
    other.j - self.j
  }
}

/// PriorityQueue-based greedy contraction planner (used to cross-check DP / scale to larger networks).
pub fn plan_greedy_pq(spec : EinsumSpec) -> Int64 {
  let k = spec.input_labels.length()
  let out_mask = labels_to_mask(spec.output_labels)
  let masks : Array[Int] = Array::make(k, 0)
  let alive : Array[Bool] = Array::make(k, true)
  let gen : Array[Int] = Array::make(k, 0)
  for i = 0; i < k; i = i + 1 {
    masks[i] = labels_to_mask(spec.input_labels[i])
  }

  let pq : @priority_queue.PriorityQueue[GreedyPair] = @priority_queue.new()
  let push_pair = fn(i : Int, j : Int) {
    let mut keep = out_mask
    for t = 0; t < k; t = t + 1 {
      if alive[t] && t != i && t != j {
        keep = keep | masks[t]
      }
    }
    let (_, cost) = pair_contraction_cost(
      masks[i],
      masks[j],
      keep,
      spec.dim_sizes,
    )
    pq.push({ neg_cost: -cost, i, j, gen_i: gen[i], gen_j: gen[j] })
  }

  for i = 0; i < k; i = i + 1 {
    for j = i + 1; j < k; j = j + 1 {
      push_pair(i, j)
    }
  }

  let mut active_count = k
  let mut total_flops = 0L
  while active_count > 1 {
    match pq.pop() {
      None => break
      Some(top) => {
        if !alive[top.i] || !alive[top.j] || gen[top.i] != top.gen_i || gen[top.j] != top.gen_j {
          continue
        }
        let mut keep = out_mask
        for t = 0; t < k; t = t + 1 {
          if alive[t] && t != top.i && t != top.j {
            keep = keep | masks[t]
          }
        }
        let (new_mask, step_flops) = pair_contraction_cost(
          masks[top.i],
          masks[top.j],
          keep,
          spec.dim_sizes,
        )
        total_flops = total_flops + step_flops
        alive[top.j] = false
        masks[top.i] = new_mask
        gen[top.i] = gen[top.i] + 1
        active_count = active_count - 1
        for t = 0; t < k; t = t + 1 {
          if alive[t] && t != top.i {
            let a = if t < top.i { t } else { top.i }
            let b = if t < top.i { top.i } else { t }
            push_pair(a, b)
          }
        }
      }
    }
  }
  total_flops
}
