// General pairwise strided transpose + batched GEMM contraction executor.

fn contains_label(arr : Array[Int], lbl : Int) -> Bool {
  for i = 0; i < arr.length(); i = i + 1 {
    if arr[i] == lbl {
      return true
    }
  }
  false
}

fn find_label_pos(arr : Array[Int], lbl : Int) -> Int {
  for i = 0; i < arr.length(); i = i + 1 {
    if arr[i] == lbl {
      return i
    }
  }
  -1
}

/// Executes a single pairwise contraction between `a` (with `labels_a`)
/// and `b` (with `labels_b`), producing a tensor ordered according to `out_labels`.
/// Handles:
///   - Batch axes (present in both inputs AND output)
///   - Left-only axes (present in a AND output, not b)
///   - Right-only axes (present in b AND output, not a)
///   - Contracted axes (present in both a and b, not in output)
///   - Inner/single-tensor reduction axes (present in only one input, not in output)
pub fn contract_pair(
  a : Tensor,
  labels_a : Array[Int],
  b : Tensor,
  labels_b : Array[Int],
  out_labels : Array[Int],
) -> Tensor {
  // Classify every label
  let batch_labels : Array[Int] = []
  let left_labels : Array[Int] = []
  let right_labels : Array[Int] = []
  let contract_labels : Array[Int] = []

  // Map label -> dimension
  let label_dim : @hashmap.HashMap[Int, Int] = @hashmap.new()
  for i = 0; i < labels_a.length(); i = i + 1 {
    label_dim[labels_a[i]] = a.shape[i]
  }
  for i = 0; i < labels_b.length(); i = i + 1 {
    label_dim[labels_b[i]] = b.shape[i]
  }

  for i = 0; i < labels_a.length(); i = i + 1 {
    let lbl = labels_a[i]
    let in_b = contains_label(labels_b, lbl)
    let in_out = contains_label(out_labels, lbl)
    if in_b && in_out {
      batch_labels.push(lbl)
    } else if in_b && !in_out {
      contract_labels.push(lbl)
    } else if !in_b && in_out {
      left_labels.push(lbl)
    }
  }
  for i = 0; i < labels_b.length(); i = i + 1 {
    let lbl = labels_b[i]
    let in_a = contains_label(labels_a, lbl)
    let in_out = contains_label(out_labels, lbl)
    if !in_a && in_out {
      right_labels.push(lbl)
    }
  }

  // Handle single-tensor trace/sum reduction if any axis is not in out and not in the other operand
  // (Here all specs have paired contractions or output axes, so batch/left/right/contract cover everything,
  //  and any unshared dropped axis reduces via sum-reduction.)
  let a_drop : Array[Int] = []
  for i = 0; i < labels_a.length(); i = i + 1 {
    let lbl = labels_a[i]
    if !contains_label(labels_b, lbl) && !contains_label(out_labels, lbl) {
      a_drop.push(lbl)
    }
  }
  let b_drop : Array[Int] = []
  for i = 0; i < labels_b.length(); i = i + 1 {
    let lbl = labels_b[i]
    if !contains_label(labels_a, lbl) && !contains_label(out_labels, lbl) {
      b_drop.push(lbl)
    }
  }

  // Build permutation for A -> [batch, left, contract, a_drop]
  let a_target_labels : Array[Int] = []
  let perm_a : Array[Int] = []
  for i = 0; i < batch_labels.length(); i = i + 1 {
    a_target_labels.push(batch_labels[i])
    perm_a.push(find_label_pos(labels_a, batch_labels[i]))
  }
  for i = 0; i < left_labels.length(); i = i + 1 {
    a_target_labels.push(left_labels[i])
    perm_a.push(find_label_pos(labels_a, left_labels[i]))
  }
  for i = 0; i < contract_labels.length(); i = i + 1 {
    a_target_labels.push(contract_labels[i])
    perm_a.push(find_label_pos(labels_a, contract_labels[i]))
  }
  for i = 0; i < a_drop.length(); i = i + 1 {
    perm_a.push(find_label_pos(labels_a, a_drop[i]))
  }

  // Build permutation for B -> [batch, contract, right, b_drop]
  let perm_b : Array[Int] = []
  for i = 0; i < batch_labels.length(); i = i + 1 {
    perm_b.push(find_label_pos(labels_b, batch_labels[i]))
  }
  for i = 0; i < contract_labels.length(); i = i + 1 {
    perm_b.push(find_label_pos(labels_b, contract_labels[i]))
  }
  for i = 0; i < right_labels.length(); i = i + 1 {
    perm_b.push(find_label_pos(labels_b, right_labels[i]))
  }
  for i = 0; i < b_drop.length(); i = i + 1 {
    perm_b.push(find_label_pos(labels_b, b_drop[i]))
  }

  let a_perm = a.permute(perm_a)
  let b_perm = b.permute(perm_b)

  let mut batch_dim = 1
  for i = 0; i < batch_labels.length(); i = i + 1 {
    batch_dim = batch_dim * label_dim[batch_labels[i]]
  }
  let mut m_dim = 1
  for i = 0; i < left_labels.length(); i = i + 1 {
    m_dim = m_dim * label_dim[left_labels[i]]
  }
  let mut n_dim = 1
  for i = 0; i < right_labels.length(); i = i + 1 {
    n_dim = n_dim * label_dim[right_labels[i]]
  }
  let mut k_dim = 1
  for i = 0; i < contract_labels.length(); i = i + 1 {
    k_dim = k_dim * label_dim[contract_labels[i]]
  }

  // Sum-reduce trailing dropped axes if any
  let a_mat = if a_drop.length() == 0 {
    a_perm.data
  } else {
    let mut drop_d = 1
    for i = 0; i < a_drop.length(); i = i + 1 {
      drop_d = drop_d * label_dim[a_drop[i]]
    }
    let outer = batch_dim * m_dim * k_dim
    let red : FixedArray[Double] = FixedArray::make(outer, 0.0)
    for o = 0; o < outer; o = o + 1 {
      let mut s = 0.0
      let base = o * drop_d
      for d = 0; d < drop_d; d = d + 1 {
        s = s + a_perm.data[base + d]
      }
      red[o] = s
    }
    red
  }

  let b_mat = if b_drop.length() == 0 {
    b_perm.data
  } else {
    let mut drop_d = 1
    for i = 0; i < b_drop.length(); i = i + 1 {
      drop_d = drop_d * label_dim[b_drop[i]]
    }
    let outer = batch_dim * k_dim * n_dim
    let red : FixedArray[Double] = FixedArray::make(outer, 0.0)
    for o = 0; o < outer; o = o + 1 {
      let mut s = 0.0
      let base = o * drop_d
      for d = 0; d < drop_d; d = d + 1 {
        s = s + b_perm.data[base + d]
      }
      red[o] = s
    }
    red
  }

  let c_data = batched_gemm(a_mat, b_mat, batch_dim, m_dim, k_dim, n_dim)

  // Intermediate label order is [batch_labels, left_labels, right_labels]
  let raw_labels : Array[Int] = []
  let raw_shape : Array[Int] = []
  for i = 0; i < batch_labels.length(); i = i + 1 {
    let lbl = batch_labels[i]
    raw_labels.push(lbl)
    raw_shape.push(label_dim[lbl])
  }
  for i = 0; i < left_labels.length(); i = i + 1 {
    let lbl = left_labels[i]
    raw_labels.push(lbl)
    raw_shape.push(label_dim[lbl])
  }
  for i = 0; i < right_labels.length(); i = i + 1 {
    let lbl = right_labels[i]
    raw_labels.push(lbl)
    raw_shape.push(label_dim[lbl])
  }

  let raw_tensor : Tensor = {
    shape: raw_shape,
    strides: compute_strides(raw_shape),
    data: c_data,
  }

  // Permute raw_tensor into requested out_labels order
  let out_perm : Array[Int] = []
  for i = 0; i < out_labels.length(); i = i + 1 {
    out_perm.push(find_label_pos(raw_labels, out_labels[i]))
  }
  raw_tensor.permute(out_perm)
}

/// Recursively executes a contraction tree plan on `tensors`.
pub fn execute_plan(
  node : PlanNode,
  tensors : Array[Tensor],
) -> (Tensor, Array[Int]) {
  match node {
    PlanNode::Leaf(id, labels) => (tensors[id], labels)
    PlanNode::Contract(left, right, out_labels, _, _) => {
      let (ta, la) = execute_plan(left, tensors)
      let (tb, lb) = execute_plan(right, tensors)
      let res = contract_pair(ta, la, tb, lb, out_labels)
      (res, out_labels)
    }
  }
}

pub fn plan_total_flops(node : PlanNode) -> Int64 {
  match node {
    PlanNode::Leaf(_, _) => 0L
    PlanNode::Contract(_, _, _, total, _) => total
  }
}
