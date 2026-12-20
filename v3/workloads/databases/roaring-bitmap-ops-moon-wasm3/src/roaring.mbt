/// Real-world Roaring Bitmap implementation with Array, 64-bit Bitset, and Run containers.
/// Supports union, intersection, difference, run optimization, cardinality, rank, and select.

const ARRAY_MAX_CARD : Int = 4096
const BITSET_WORDS : Int = 1024

pub enum Container {
  ArrayC(Array[Int])
  BitsetC(FixedArray[UInt64], Int)
  RunC(Array[Int], Array[Int])
}

pub struct RoaringBitmap {
  keys : Array[Int]
  containers : Array[Container]
}

fn popcnt64(x : UInt64) -> Int {
  let mut v = x
  v = v - ((v >> 1) & 0x5555555555555555UL)
  v = (v & 0x3333333333333333UL) + ((v >> 2) & 0x3333333333333333UL)
  v = (v + (v >> 4)) & 0x0F0F0F0F0F0F0F0FUL
  ((v * 0x0101010101010101UL) >> 56).to_int()
}

fn ctz64(x : UInt64) -> Int {
  if x == 0UL {
    return 64
  }
  let mut n = 0
  let mut v = x
  if (v & 0x00000000FFFFFFFFUL) == 0UL {
    n = n + 32
    v = v >> 32
  }
  if (v & 0x000000000000FFFFUL) == 0UL {
    n = n + 16
    v = v >> 16
  }
  if (v & 0x00000000000000FFUL) == 0UL {
    n = n + 8
    v = v >> 8
  }
  if (v & 0x000000000000000FUL) == 0UL {
    n = n + 4
    v = v >> 4
  }
  if (v & 0x0000000000000003UL) == 0UL {
    n = n + 2
    v = v >> 2
  }
  if (v & 0x0000000000000001UL) == 0UL {
    n = n + 1
  }
  n
}

fn select_bit_in_word(word : UInt64, rank : Int) -> Int {
  let mut w = word
  let mut rem = rank
  while w != 0UL {
    let tz = ctz64(w)
    if rem == 0 {
      return tz
    }
    rem = rem - 1
    w = w & (w - 1UL)
  }
  -1
}

fn binary_search(arr : Array[Int], target : Int) -> Int {
  let mut lo = 0
  let mut hi = arr.length() - 1
  while lo <= hi {
    let mid = (lo + hi) >> 1
    let v = arr[mid]
    if v == target {
      return mid
    } else if v < target {
      lo = mid + 1
    } else {
      hi = mid - 1
    }
  }
  -(lo + 1)
}

fn container_cardinality(c : Container) -> Int {
  match c {
    ArrayC(a) => a.length()
    BitsetC(_, card) => card
    RunC(_, lens) => {
      let mut total = 0
      for i = 0; i < lens.length(); i = i + 1 {
        total = total + lens[i] + 1
      }
      total
    }
  }
}

fn container_to_bitset(c : Container) -> (FixedArray[UInt64], Int) {
  let words = FixedArray::make(BITSET_WORDS, 0UL)
  match c {
    ArrayC(a) => {
      for i = 0; i < a.length(); i = i + 1 {
        let v = a[i]
        let w = v >> 6
        let b = v & 63
        words[w] = words[w] | (1UL << b)
      }
      (words, a.length())
    }
    BitsetC(src, card) => {
      for i = 0; i < BITSET_WORDS; i = i + 1 {
        words[i] = src[i]
      }
      (words, card)
    }
    RunC(starts, lens) => {
      let mut card = 0
      for i = 0; i < starts.length(); i = i + 1 {
        let s = starts[i]
        let e = s + lens[i]
        card = card + lens[i] + 1
        set_bitset_range(words, s, e)
      }
      (words, card)
    }
  }
}

fn set_bitset_range(words : FixedArray[UInt64], lo : Int, hi : Int) -> Unit {
  let start_w = lo >> 6
  let end_w = hi >> 6
  let start_b = lo & 63
  let end_b = hi & 63
  let all_ones = 0xFFFFFFFFFFFFFFFFUL
  if start_w == end_w {
    let mask = (all_ones << start_b) & (all_ones >> (63 - end_b))
    words[start_w] = words[start_w] | mask
  } else {
    words[start_w] = words[start_w] | (all_ones << start_b)
    for w = start_w + 1; w < end_w; w = w + 1 {
      words[w] = all_ones
    }
    words[end_w] = words[end_w] | (all_ones >> (63 - end_b))
  }
}

fn bitset_to_array(words : FixedArray[UInt64], card : Int) -> Array[Int] {
  let out = Array(capacity=card)
  for w = 0; w < BITSET_WORDS; w = w + 1 {
    let mut word = words[w]
    let base = w << 6
    while word != 0UL {
      let tz = ctz64(word)
      out.push(base + tz)
      word = word & (word - 1UL)
    }
  }
  out
}

fn bitset_to_container(words : FixedArray[UInt64], card : Int) -> Container {
  if card <= ARRAY_MAX_CARD {
    ArrayC(bitset_to_array(words, card))
  } else {
    BitsetC(words, card)
  }
}

fn container_to_runs(c : Container) -> Container {
  match c {
    RunC(_, _) => c
    ArrayC(a) => {
      let n = a.length()
      if n == 0 {
        return ArrayC(a)
      }
      let mut num_runs = 1
      for i = 1; i < n; i = i + 1 {
        if a[i] != a[i - 1] + 1 {
          num_runs = num_runs + 1
        }
      }
      // Run container is strictly more compact when 2*num_runs < n
      if num_runs * 2 >= n {
        return ArrayC(a)
      }
      let starts = Array(capacity=num_runs)
      let lens = Array(capacity=num_runs)
      let mut s = a[0]
      let mut prev = s
      for i = 1; i < n; i = i + 1 {
        let cur = a[i]
        if cur == prev + 1 {
          prev = cur
        } else {
          starts.push(s)
          lens.push(prev - s)
          s = cur
          prev = cur
        }
      }
      starts.push(s)
      lens.push(prev - s)
      RunC(starts, lens)
    }
    BitsetC(words, card) => {
      // Count runs using bitwise transition trick
      let mut num_runs = 0
      let mut prev_hi = 0UL
      for w = 0; w < BITSET_WORDS; w = w + 1 {
        let cur = words[w]
        let starts_mask = cur & (((cur << 1) | prev_hi).lnot())
        num_runs = num_runs + popcnt64(starts_mask)
        prev_hi = cur >> 63
      }
      // Compact threshold: 2048 runs takes 8192 bytes, same as bitset
      if num_runs >= 2048 {
        return BitsetC(words, card)
      }
      let starts = Array(capacity=num_runs)
      let lens = Array(capacity=num_runs)
      let mut in_run = false
      let mut run_start = 0
      for w = 0; w < BITSET_WORDS; w = w + 1 {
        let word = words[w]
        let base = w << 6
        if word == 0UL {
          if in_run {
            starts.push(run_start)
            lens.push(base - 1 - run_start)
            in_run = false
          }
        } else if word == 0xFFFFFFFFFFFFFFFFUL {
          if !in_run {
            run_start = base
            in_run = true
          }
        } else {
          for b = 0; b < 64; b = b + 1 {
            let bit = (word >> b) & 1UL
            if bit != 0UL {
              if !in_run {
                run_start = base + b
                in_run = true
              }
            } else if in_run {
              starts.push(run_start)
              lens.push(base + b - 1 - run_start)
              in_run = false
            }
          }
        }
      }
      if in_run {
        starts.push(run_start)
        lens.push(65535 - run_start)
      }
      RunC(starts, lens)
    }
  }
}

fn container_contains(c : Container, low : Int) -> Bool {
  match c {
    ArrayC(a) => binary_search(a, low) >= 0
    BitsetC(words, _) => ((words[low >> 6] >> (low & 63)) & 1UL) != 0UL
    RunC(starts, lens) => {
      let idx = binary_search(starts, low)
      if idx >= 0 {
        true
      } else {
        let ins = -(idx + 1)
        if ins == 0 {
          false
        } else {
          let p = ins - 1
          low <= starts[p] + lens[p]
        }
      }
    }
  }
}

fn container_rank(c : Container, low : Int) -> Int {
  match c {
    ArrayC(a) => {
      let idx = binary_search(a, low)
      if idx >= 0 { idx + 1 } else { -(idx + 1) }
    }
    BitsetC(words, _) => {
      let w_idx = low >> 6
      let b_idx = low & 63
      let mut total = 0
      for w = 0; w < w_idx; w = w + 1 {
        total = total + popcnt64(words[w])
      }
      let mask = 0xFFFFFFFFFFFFFFFFUL >> (63 - b_idx)
      total + popcnt64(words[w_idx] & mask)
    }
    RunC(starts, lens) => {
      let mut total = 0
      for i = 0; i < starts.length(); i = i + 1 {
        let s = starts[i]
        if s > low {
          break
        }
        let e = s + lens[i]
        if e <= low {
          total = total + lens[i] + 1
        } else {
          total = total + (low - s + 1)
          break
        }
      }
      total
    }
  }
}

fn container_select(c : Container, rank : Int) -> Int {
  match c {
    ArrayC(a) => a[rank]
    BitsetC(words, _) => {
      let mut rem = rank
      for w = 0; w < BITSET_WORDS; w = w + 1 {
        let pc = popcnt64(words[w])
        if rem < pc {
          return (w << 6) + select_bit_in_word(words[w], rem)
        }
        rem = rem - pc
      }
      -1
    }
    RunC(starts, lens) => {
      let mut rem = rank
      for i = 0; i < starts.length(); i = i + 1 {
        let count = lens[i] + 1
        if rem < count {
          return starts[i] + rem
        }
        rem = rem - count
      }
      -1
    }
  }
}

fn array_union(a : Array[Int], b : Array[Int]) -> Container {
  let na = a.length()
  let nb = b.length()
  if na + nb > ARRAY_MAX_CARD {
    let words = FixedArray::make(BITSET_WORDS, 0UL)
    let mut card = 0
    for i = 0; i < na; i = i + 1 {
      let v = a[i]
      words[v >> 6] = words[v >> 6] | (1UL << (v & 63))
    }
    for i = 0; i < nb; i = i + 1 {
      let v = b[i]
      words[v >> 6] = words[v >> 6] | (1UL << (v & 63))
    }
    for w = 0; w < BITSET_WORDS; w = w + 1 {
      card = card + popcnt64(words[w])
    }
    return bitset_to_container(words, card)
  }
  let out = Array(capacity=na + nb)
  let mut i = 0
  let mut j = 0
  while i < na && j < nb {
    let va = a[i]
    let vb = b[j]
    if va < vb {
      out.push(va)
      i = i + 1
    } else if vb < va {
      out.push(vb)
      j = j + 1
    } else {
      out.push(va)
      i = i + 1
      j = j + 1
    }
  }
  while i < na {
    out.push(a[i])
    i = i + 1
  }
  while j < nb {
    out.push(b[j])
    j = j + 1
  }
  ArrayC(out)
}

fn array_intersect(a : Array[Int], b : Array[Int]) -> Container {
  let na = a.length()
  let nb = b.length()
  let cap = if na < nb { na } else { nb }
  let out = Array(capacity=cap)
  let mut i = 0
  let mut j = 0
  while i < na && j < nb {
    let va = a[i]
    let vb = b[j]
    if va == vb {
      out.push(va)
      i = i + 1
      j = j + 1
    } else if va < vb {
      i = i + 1
    } else {
      j = j + 1
    }
  }
  ArrayC(out)
}

fn array_difference(a : Array[Int], b : Array[Int]) -> Container {
  let na = a.length()
  let nb = b.length()
  let out = Array(capacity=na)
  let mut i = 0
  let mut j = 0
  while i < na && j < nb {
    let va = a[i]
    let vb = b[j]
    if va < vb {
      out.push(va)
      i = i + 1
    } else if vb < va {
      j = j + 1
    } else {
      i = i + 1
      j = j + 1
    }
  }
  while i < na {
    out.push(a[i])
    i = i + 1
  }
  ArrayC(out)
}

fn run_union(s1 : Array[Int], l1 : Array[Int], s2 : Array[Int], l2 : Array[Int]) -> Container {
  let n1 = s1.length()
  let n2 = s2.length()
  let out_s = Array(capacity=n1 + n2)
  let out_l = Array(capacity=n1 + n2)
  let mut i = 0
  let mut j = 0
  while i < n1 || j < n2 {
    let mut cs = 0
    let mut ce = 0
    if j >= n2 || (i < n1 && s1[i] <= s2[j]) {
      cs = s1[i]
      ce = cs + l1[i]
      i = i + 1
    } else {
      cs = s2[j]
      ce = cs + l2[j]
      j = j + 1
    }
    let m = out_s.length()
    if m > 0 {
      let ps = out_s[m - 1]
      let pe = ps + out_l[m - 1]
      if cs <= pe + 1 {
        if ce > pe {
          out_l[m - 1] = ce - ps
        }
        continue
      }
    }
    out_s.push(cs)
    out_l.push(ce - cs)
  }
  RunC(out_s, out_l)
}

fn run_intersect(s1 : Array[Int], l1 : Array[Int], s2 : Array[Int], l2 : Array[Int]) -> Container {
  let n1 = s1.length()
  let n2 = s2.length()
  let out_s = []
  let out_l = []
  let mut i = 0
  let mut j = 0
  while i < n1 && j < n2 {
    let a0 = s1[i]
    let a1 = a0 + l1[i]
    let b0 = s2[j]
    let b1 = b0 + l2[j]
    let lo = if a0 > b0 { a0 } else { b0 }
    let hi = if a1 < b1 { a1 } else { b1 }
    if lo <= hi {
      out_s.push(lo)
      out_l.push(hi - lo)
    }
    if a1 < b1 {
      i = i + 1
    } else {
      j = j + 1
    }
  }
  RunC(out_s, out_l)
}

fn container_clone(c : Container) -> Container {
  match c {
    ArrayC(a) => {
      let out = Array(capacity=a.length())
      for i = 0; i < a.length(); i = i + 1 {
        out.push(a[i])
      }
      ArrayC(out)
    }
    BitsetC(words, card) => {
      let out = FixedArray::make(BITSET_WORDS, 0UL)
      for i = 0; i < BITSET_WORDS; i = i + 1 {
        out[i] = words[i]
      }
      BitsetC(out, card)
    }
    RunC(s, l) => {
      let ns = Array(capacity=s.length())
      let nl = Array(capacity=l.length())
      for i = 0; i < s.length(); i = i + 1 {
        ns.push(s[i])
        nl.push(l[i])
      }
      RunC(ns, nl)
    }
  }
}

fn container_union(c1 : Container, c2 : Container) -> Container {
  match (c1, c2) {
    (ArrayC(a), ArrayC(b)) => array_union(a, b)
    (RunC(s1, l1), RunC(s2, l2)) => run_union(s1, l1, s2, l2)
    (BitsetC(w1, _), BitsetC(w2, _)) => {
      let out = FixedArray::make(BITSET_WORDS, 0UL)
      let mut card = 0
      for w = 0; w < BITSET_WORDS; w = w + 1 {
        let v = w1[w] | w2[w]
        out[w] = v
        card = card + popcnt64(v)
      }
      BitsetC(out, card)
    }
    _ => {
      let (w1, _) = container_to_bitset(c1)
      let (w2, _) = container_to_bitset(c2)
      let mut card = 0
      for w = 0; w < BITSET_WORDS; w = w + 1 {
        let v = w1[w] | w2[w]
        w1[w] = v
        card = card + popcnt64(v)
      }
      bitset_to_container(w1, card)
    }
  }
}

fn container_intersect(c1 : Container, c2 : Container) -> Container {
  match (c1, c2) {
    (ArrayC(a), ArrayC(b)) => array_intersect(a, b)
    (RunC(s1, l1), RunC(s2, l2)) => run_intersect(s1, l1, s2, l2)
    (ArrayC(a), BitsetC(w, _)) => {
      let out = []
      for i = 0; i < a.length(); i = i + 1 {
        let v = a[i]
        if ((w[v >> 6] >> (v & 63)) & 1UL) != 0UL {
          out.push(v)
        }
      }
      ArrayC(out)
    }
    (BitsetC(w, _), ArrayC(a)) => {
      let out = []
      for i = 0; i < a.length(); i = i + 1 {
        let v = a[i]
        if ((w[v >> 6] >> (v & 63)) & 1UL) != 0UL {
          out.push(v)
        }
      }
      ArrayC(out)
    }
    (BitsetC(w1, _), BitsetC(w2, _)) => {
      let out = FixedArray::make(BITSET_WORDS, 0UL)
      let mut card = 0
      for w = 0; w < BITSET_WORDS; w = w + 1 {
        let v = w1[w] & w2[w]
        out[w] = v
        card = card + popcnt64(v)
      }
      bitset_to_container(out, card)
    }
    _ => {
      let (w1, _) = container_to_bitset(c1)
      let (w2, _) = container_to_bitset(c2)
      let mut card = 0
      for w = 0; w < BITSET_WORDS; w = w + 1 {
        let v = w1[w] & w2[w]
        w1[w] = v
        card = card + popcnt64(v)
      }
      bitset_to_container(w1, card)
    }
  }
}

fn container_difference(c1 : Container, c2 : Container) -> Container {
  match (c1, c2) {
    (ArrayC(a), ArrayC(b)) => array_difference(a, b)
    (ArrayC(a), BitsetC(w, _)) => {
      let out = []
      for i = 0; i < a.length(); i = i + 1 {
        let v = a[i]
        if ((w[v >> 6] >> (v & 63)) & 1UL) == 0UL {
          out.push(v)
        }
      }
      ArrayC(out)
    }
    (BitsetC(w1, _), BitsetC(w2, _)) => {
      let out = FixedArray::make(BITSET_WORDS, 0UL)
      let mut card = 0
      for w = 0; w < BITSET_WORDS; w = w + 1 {
        let v = w1[w] & w2[w].lnot()
        out[w] = v
        card = card + popcnt64(v)
      }
      bitset_to_container(out, card)
    }
    _ => {
      let (w1, _) = container_to_bitset(c1)
      let (w2, _) = container_to_bitset(c2)
      let mut card = 0
      for w = 0; w < BITSET_WORDS; w = w + 1 {
        let v = w1[w] & w2[w].lnot()
        w1[w] = v
        card = card + popcnt64(v)
      }
      bitset_to_container(w1, card)
    }
  }
}

fn container_add(c : Container, low : Int) -> Container {
  match c {
    ArrayC(a) => {
      let idx = binary_search(a, low)
      if idx >= 0 {
        return ArrayC(a)
      }
      let pos = -(idx + 1)
      if a.length() >= ARRAY_MAX_CARD {
        let (words, card) = container_to_bitset(ArrayC(a))
        words[low >> 6] = words[low >> 6] | (1UL << (low & 63))
        BitsetC(words, card + 1)
      } else {
        a.push(0)
        let mut k = a.length() - 1
        while k > pos {
          a[k] = a[k - 1]
          k = k - 1
        }
        a[pos] = low
        ArrayC(a)
      }
    }
    BitsetC(words, card) => {
      let w = low >> 6
      let mask = 1UL << (low & 63)
      if (words[w] & mask) == 0UL {
        words[w] = words[w] | mask
        BitsetC(words, card + 1)
      } else {
        BitsetC(words, card)
      }
    }
    RunC(s, l) => {
      let single_s = [low]
      let single_l = [0]
      run_union(s, l, single_s, single_l)
    }
  }
}

pub fn RoaringBitmap::new() -> RoaringBitmap {
  { keys: [], containers: [] }
}

pub fn RoaringBitmap::add(self : RoaringBitmap, value : UInt) -> Unit {
  let hi = (value >> 16).reinterpret_as_int()
  let lo = (value & 0xFFFFU).reinterpret_as_int()
  let idx = binary_search(self.keys, hi)
  if idx >= 0 {
    self.containers[idx] = container_add(self.containers[idx], lo)
  } else {
    let pos = -(idx + 1)
    self.keys.push(0)
    self.containers.push(ArrayC([]))
    let mut k = self.keys.length() - 1
    while k > pos {
      self.keys[k] = self.keys[k - 1]
      self.containers[k] = self.containers[k - 1]
      k = k - 1
    }
    self.keys[pos] = hi
    self.containers[pos] = ArrayC([lo])
  }
}

pub fn RoaringBitmap::add_range(self : RoaringBitmap, lo_val : UInt, hi_val : UInt) -> Unit {
  if lo_val > hi_val {
    return
  }
  let start_hi = (lo_val >> 16).reinterpret_as_int()
  let end_hi = (hi_val >> 16).reinterpret_as_int()
  for h = start_hi; h <= end_hi; h = h + 1 {
    let r_lo = if h == start_hi { (lo_val & 0xFFFFU).reinterpret_as_int() } else { 0 }
    let r_hi = if h == end_hi { (hi_val & 0xFFFFU).reinterpret_as_int() } else { 65535 }
    let run_c = RunC([r_lo], [r_hi - r_lo])
    let idx = binary_search(self.keys, h)
    if idx >= 0 {
      self.containers[idx] = container_union(self.containers[idx], run_c)
    } else {
      let pos = -(idx + 1)
      self.keys.push(0)
      self.containers.push(ArrayC([]))
      let mut k = self.keys.length() - 1
      while k > pos {
        self.keys[k] = self.keys[k - 1]
        self.containers[k] = self.containers[k - 1]
        k = k - 1
      }
      self.keys[pos] = h
      self.containers[pos] = run_c
    }
  }
}

pub fn RoaringBitmap::run_optimize(self : RoaringBitmap) -> Unit {
  for i = 0; i < self.containers.length(); i = i + 1 {
    self.containers[i] = container_to_runs(self.containers[i])
  }
}

pub fn RoaringBitmap::cardinality(self : RoaringBitmap) -> UInt {
  let mut total = 0
  for i = 0; i < self.containers.length(); i = i + 1 {
    total = total + container_cardinality(self.containers[i])
  }
  total.reinterpret_as_uint()
}

pub fn RoaringBitmap::contains(self : RoaringBitmap, value : UInt) -> Bool {
  let hi = (value >> 16).reinterpret_as_int()
  let lo = (value & 0xFFFFU).reinterpret_as_int()
  let idx = binary_search(self.keys, hi)
  if idx < 0 {
    false
  } else {
    container_contains(self.containers[idx], lo)
  }
}

pub fn RoaringBitmap::rank(self : RoaringBitmap, value : UInt) -> UInt {
  let hi = (value >> 16).reinterpret_as_int()
  let lo = (value & 0xFFFFU).reinterpret_as_int()
  let mut total = 0
  for i = 0; i < self.keys.length(); i = i + 1 {
    let k = self.keys[i]
    if k < hi {
      total = total + container_cardinality(self.containers[i])
    } else if k == hi {
      total = total + container_rank(self.containers[i], lo)
      break
    } else {
      break
    }
  }
  total.reinterpret_as_uint()
}

pub fn RoaringBitmap::select(self : RoaringBitmap, k : UInt) -> UInt {
  let mut rem = k.reinterpret_as_int()
  for i = 0; i < self.containers.length(); i = i + 1 {
    let card = container_cardinality(self.containers[i])
    if rem < card {
      let lo = container_select(self.containers[i], rem)
      return (self.keys[i].reinterpret_as_uint() << 16) | lo.reinterpret_as_uint()
    }
    rem = rem - card
  }
  0xFFFFFFFFU
}

pub fn RoaringBitmap::union(self : RoaringBitmap, other : RoaringBitmap) -> RoaringBitmap {
  let out = RoaringBitmap::new()
  let n1 = self.keys.length()
  let n2 = other.keys.length()
  let mut i = 0
  let mut j = 0
  while i < n1 && j < n2 {
    let k1 = self.keys[i]
    let k2 = other.keys[j]
    if k1 < k2 {
      out.keys.push(k1)
      out.containers.push(container_clone(self.containers[i]))
      i = i + 1
    } else if k2 < k1 {
      out.keys.push(k2)
      out.containers.push(container_clone(other.containers[j]))
      j = j + 1
    } else {
      out.keys.push(k1)
      out.containers.push(container_union(self.containers[i], other.containers[j]))
      i = i + 1
      j = j + 1
    }
  }
  while i < n1 {
    out.keys.push(self.keys[i])
    out.containers.push(container_clone(self.containers[i]))
    i = i + 1
  }
  while j < n2 {
    out.keys.push(other.keys[j])
    out.containers.push(container_clone(other.containers[j]))
    j = j + 1
  }
  out
}

pub fn RoaringBitmap::intersect(self : RoaringBitmap, other : RoaringBitmap) -> RoaringBitmap {
  let out = RoaringBitmap::new()
  let n1 = self.keys.length()
  let n2 = other.keys.length()
  let mut i = 0
  let mut j = 0
  while i < n1 && j < n2 {
    let k1 = self.keys[i]
    let k2 = other.keys[j]
    if k1 < k2 {
      i = i + 1
    } else if k2 < k1 {
      j = j + 1
    } else {
      let c = container_intersect(self.containers[i], other.containers[j])
      if container_cardinality(c) > 0 {
        out.keys.push(k1)
        out.containers.push(c)
      }
      i = i + 1
      j = j + 1
    }
  }
  out
}

pub fn RoaringBitmap::difference(self : RoaringBitmap, other : RoaringBitmap) -> RoaringBitmap {
  let out = RoaringBitmap::new()
  let n1 = self.keys.length()
  let n2 = other.keys.length()
  let mut i = 0
  let mut j = 0
  while i < n1 && j < n2 {
    let k1 = self.keys[i]
    let k2 = other.keys[j]
    if k1 < k2 {
      out.keys.push(k1)
      out.containers.push(container_clone(self.containers[i]))
      i = i + 1
    } else if k2 < k1 {
      j = j + 1
    } else {
      let c = container_difference(self.containers[i], other.containers[j])
      if container_cardinality(c) > 0 {
        out.keys.push(k1)
        out.containers.push(c)
      }
      i = i + 1
      j = j + 1
    }
  }
  while i < n1 {
    out.keys.push(self.keys[i])
    out.containers.push(container_clone(self.containers[i]))
    i = i + 1
  }
  out
}
