///|
/// 1-indexed Fenwick Tree (Binary Indexed Tree) storing integer recombination link weights
/// across active coalescent lineages for O(log N) weighted sampling and updates.
pub struct FenwickTree {
  tree : FixedArray[Int64]
  vals : FixedArray[Int64]
  cap : Int
  mut total_sum : Int64
}

///|
pub fn FenwickTree::new(cap : Int) -> FenwickTree {
  {
    tree: FixedArray::make(cap + 1, 0L),
    vals: FixedArray::make(cap + 1, 0L),
    cap,
    total_sum: 0L,
  }
}

///|
pub fn FenwickTree::set_value(
  self : FenwickTree,
  idx0 : Int,
  new_val : Int64,
) -> Unit {
  let pos = idx0 + 1
  if pos < 1 || pos > self.cap {
    return
  }
  let delta = new_val - self.vals[pos]
  if delta == 0L {
    return
  }
  self.vals[pos] = new_val
  self.total_sum = self.total_sum + delta
  let mut i = pos
  while i <= self.cap {
    self.tree[i] = self.tree[i] + delta
    i = i + (i & -i)
  }
}

///|
pub fn FenwickTree::get_value(self : FenwickTree, idx0 : Int) -> Int64 {
  let pos = idx0 + 1
  if pos < 1 || pos > self.cap {
    0L
  } else {
    self.vals[pos]
  }
}

///|
/// Binary lifting descent returning (0-based index, prefix_sum_before_index)
/// for the smallest index whose cumulative sum > `target`.
pub fn FenwickTree::find_cumulative(
  self : FenwickTree,
  target : Int64,
) -> (Int, Int64) {
  let mut bit_mask = 1
  while (bit_mask << 1) <= self.cap {
    bit_mask = bit_mask << 1
  }
  let mut idx = 0
  let mut acc = 0L
  let mut step = bit_mask
  while step > 0 {
    let next = idx + step
    if next <= self.cap && acc + self.tree[next] <= target {
      acc = acc + self.tree[next]
      idx = next
    }
    step = step >> 1
  }
  // `idx` is 1-based count of elements with prefix <= target, so target element is at 0-based `idx`
  let found = if idx >= self.cap { self.cap - 1 } else { idx }
  (found, acc)
}
