pub struct SplitMix64 {
  mut state : UInt64
}

pub fn SplitMix64::new(seed : UInt64) -> SplitMix64 {
  { state: seed }
}

pub fn SplitMix64::next_u64(self : SplitMix64) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn SplitMix64::next_field(
  self : SplitMix64,
  field : FieldCtx,
) -> @bigint.BigInt {
  let hi = self.next_u64() & 0x7fffffffffffffffUL
  let lo = self.next_u64()
  let v = (@bigint.BigInt::from_uint64(hi) << 64) +
    @bigint.BigInt::from_uint64(lo)
  field.norm(v)
}

pub fn deal_tree(
  field : FieldCtx,
  rng : SplitMix64,
  node : AccessNode,
  secret : @bigint.BigInt,
  out : Array[Share],
) -> Unit {
  match node {
    Leaf(id, role) => out.push({ id, role, value: field.norm(secret) })
    Threshold(k, children) => {
      let coeffs : Array[@bigint.BigInt] = [field.norm(secret)]
      for _i = 1; _i < k; _i = _i + 1 {
        coeffs.push(rng.next_field(field))
      }
      for i = 0; i < children.length(); i = i + 1 {
        let x = @bigint.BigInt::from_int(i + 1)
        let sub_secret = eval_poly(field, coeffs, x)
        deal_tree(field, rng, children[i], sub_secret, out)
      }
    }
  }
}

/// Evaluates hierarchical threshold policy using a typed policy-filter closure.
pub fn reconstruct_tree(
  field : FieldCtx,
  node : AccessNode,
  held : @hashmap.HashMap[Int, @bigint.BigInt],
  policy_filter : (Int, @bigint.BigInt) -> Bool,
) -> @bigint.BigInt? {
  match node {
    Leaf(id, _role) =>
      match held.get(id) {
        Some(v) =>
          if policy_filter(id, v) {
            Some(field.norm(v))
          } else {
            None
          }
        None => None
      }
    Threshold(k, children) => {
      let pts : Array[(Int, @bigint.BigInt)] = []
      fn collect_child(idx : Int) -> Unit {
        if idx >= children.length() || pts.length() >= k {
          ()
        } else {
          match reconstruct_tree(field, children[idx], held, policy_filter) {
            Some(sub_val) => pts.push((idx + 1, sub_val))
            None => ()
          }
          collect_child(idx + 1)
        }
      }
      collect_child(0)
      if pts.length() < k {
        None
      } else {
        Some(lagrange_at_zero(field, pts))
      }
    }
  }
}

pub fn count_leaves(node : AccessNode) -> Int {
  match node {
    Leaf(_, _) => 1
    Threshold(_, children) => {
      let mut sum = 0
      for i = 0; i < children.length(); i = i + 1 {
        sum += count_leaves(children[i])
      }
      sum
    }
  }
}
