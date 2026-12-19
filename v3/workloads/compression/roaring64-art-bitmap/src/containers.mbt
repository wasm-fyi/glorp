// ============================================================================
// 16-bit Roaring Containers (Array / Bitset / Run) on WasmGC
// ============================================================================

let array_max_size : Int = 4096
let bitset_words : Int = 1024

priv struct RunPair {
  start : Int
  len_m1 : Int // run covers [start, start + len_m1] inclusive
}

priv enum Container {
  ArrayC(Array[Int])
  BitsetC(Array[UInt64], Ref[Int])
  RunC(Array[RunPair])
}

fn popcnt64(x : UInt64) -> Int {
  x.popcnt()
}

fn lower_bound_int(arr : Array[Int], x : Int) -> Int {
  let mut lo = 0
  let mut hi = arr.length()
  while lo < hi {
    let mid = (lo + hi) >> 1
    if arr[mid] < x {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

fn Container::cardinality(self : Container) -> Int {
  match self {
    ArrayC(arr) => arr.length()
    BitsetC(_, card) => card.val
    RunC(runs) => {
      let mut s = 0
      for i = 0; i < runs.length(); i = i + 1 {
        s = s + runs[i].len_m1 + 1
      }
      s
    }
  }
}

fn Container::is_empty(self : Container) -> Bool {
  self.cardinality() == 0
}

fn Container::contains(self : Container, x : Int) -> Bool {
  match self {
    ArrayC(arr) => {
      let idx = lower_bound_int(arr, x)
      idx < arr.length() && arr[idx] == x
    }
    BitsetC(words, _) => {
      let w = x >> 6
      let b = x & 63
      ((words[w] >> b) & 1UL) != 0UL
    }
    RunC(runs) => {
      let mut lo = 0
      let mut hi = runs.length()
      while lo < hi {
        let mid = (lo + hi) >> 1
        let r = runs[mid]
        if x < r.start {
          hi = mid
        } else if x > r.start + r.len_m1 {
          lo = mid + 1
        } else {
          return true
        }
      }
      false
    }
  }
}

fn Container::to_bitset(self : Container) -> Container {
  match self {
    BitsetC(words, card) => BitsetC(words.copy(), { val: card.val })
    ArrayC(arr) => {
      let words : Array[UInt64] = Array::make(bitset_words, 0UL)
      for i = 0; i < arr.length(); i = i + 1 {
        let v = arr[i]
        let w = v >> 6
        words[w] = words[w] | (1UL << (v & 63))
      }
      BitsetC(words, { val: arr.length() })
    }
    RunC(runs) => {
      let words : Array[UInt64] = Array::make(bitset_words, 0UL)
      let mut card = 0
      for i = 0; i < runs.length(); i = i + 1 {
        let r = runs[i]
        card = card + r.len_m1 + 1
        for v = r.start; v <= r.start + r.len_m1; v = v + 1 {
          let w = v >> 6
          words[w] = words[w] | (1UL << (v & 63))
        }
      }
      BitsetC(words, { val: card })
    }
  }
}

fn Container::to_array(self : Container) -> Array[Int] {
  match self {
    ArrayC(arr) => arr.copy()
    BitsetC(words, card) => {
      let out : Array[Int] = []
      if card.val == 0 {
        return out
      }
      for wi = 0; wi < bitset_words; wi = wi + 1 {
        let mut w = words[wi]
        let base = wi << 6
        while w != 0UL {
          let tz = w.ctz()
          out.push(base + tz)
          w = w & (w - 1UL)
        }
      }
      out
    }
    RunC(runs) => {
      let out : Array[Int] = []
      for i = 0; i < runs.length(); i = i + 1 {
        let r = runs[i]
        for v = r.start; v <= r.start + r.len_m1; v = v + 1 {
          out.push(v)
        }
      }
      out
    }
  }
}

fn Container::copy_c(self : Container) -> Container {
  match self {
    ArrayC(arr) => ArrayC(arr.copy())
    BitsetC(words, card) => BitsetC(words.copy(), { val: card.val })
    RunC(runs) => RunC(runs.copy())
  }
}

fn Container::insert(self : Container, x : Int) -> Container {
  match self {
    ArrayC(arr) => {
      let idx = lower_bound_int(arr, x)
      if idx < arr.length() && arr[idx] == x {
        return self
      }
      if arr.length() < array_max_size {
        arr.insert(idx, x)
        return self
      }
      let bs = self.to_bitset()
      bs.insert(x)
    }
    BitsetC(words, card) => {
      let w = x >> 6
      let mask = 1UL << (x & 63)
      if (words[w] & mask) == 0UL {
        words[w] = words[w] | mask
        card.val = card.val + 1
      }
      self
    }
    RunC(_) => {
      if self.contains(x) {
        return self
      }
      let bs = self.to_bitset()
      bs.insert(x).optimize()
    }
  }
}

fn Container::remove(self : Container, x : Int) -> Container {
  match self {
    ArrayC(arr) => {
      let idx = lower_bound_int(arr, x)
      if idx < arr.length() && arr[idx] == x {
        let _ = arr.remove(idx)
      }
      self
    }
    BitsetC(words, card) => {
      let w = x >> 6
      let mask = 1UL << (x & 63)
      if (words[w] & mask) != 0UL {
        words[w] = words[w] & mask.lnot()
        card.val = card.val - 1
      }
      if card.val <= array_max_size {
        ArrayC(self.to_array())
      } else {
        self
      }
    }
    RunC(_) => {
      if !self.contains(x) {
        return self
      }
      let bs = self.to_bitset()
      bs.remove(x).optimize()
    }
  }
}

fn count_runs_array(arr : Array[Int]) -> Int {
  if arr.length() == 0 {
    return 0
  }
  let mut runs = 1
  for i = 1; i < arr.length(); i = i + 1 {
    if arr[i] != arr[i - 1] + 1 {
      runs = runs + 1
    }
  }
  runs
}

fn Container::optimize(self : Container) -> Container {
  match self {
    ArrayC(arr) => {
      let n = arr.length()
      if n == 0 {
        return self
      }
      let r = count_runs_array(arr)
      if 2 + 4 * r < 2 + 2 * n {
        let runs : Array[RunPair] = []
        let mut s = arr[0]
        let mut prev = s
        for i = 1; i < n; i = i + 1 {
          if arr[i] == prev + 1 {
            prev = arr[i]
          } else {
            runs.push({ start: s, len_m1: prev - s })
            s = arr[i]
            prev = s
          }
        }
        runs.push({ start: s, len_m1: prev - s })
        RunC(runs)
      } else {
        self
      }
    }
    BitsetC(words, card) => {
      let c = card.val
      // Count runs across 1024 words using bit transitions
      let mut runs = 0
      let mut prev_hi = 0UL
      for i = 0; i < bitset_words; i = i + 1 {
        let w = words[i]
        let starts = w & ((w << 1) | prev_hi).lnot()
        runs = runs + popcnt64(starts)
        prev_hi = w >> 63
      }
      let run_bytes = 2 + 4 * runs
      let arr_bytes = if c <= array_max_size { 2 + 2 * c } else { 100000 }
      if run_bytes < 8192 && run_bytes < arr_bytes {
        let arr = self.to_array()
        ArrayC(arr).optimize()
      } else if c <= array_max_size {
        ArrayC(self.to_array())
      } else {
        self
      }
    }
    RunC(runs) => {
      let c = self.cardinality()
      let run_bytes = 2 + 4 * runs.length()
      if c <= array_max_size && 2 + 2 * c < run_bytes {
        ArrayC(self.to_array())
      } else if run_bytes > 8192 {
        self.to_bitset()
      } else {
        self
      }
    }
  }
}

// Rank: number of elements <= x
fn Container::rank16(self : Container, x : Int) -> Int {
  match self {
    ArrayC(arr) => {
      let idx = lower_bound_int(arr, x)
      if idx < arr.length() && arr[idx] == x {
        idx + 1
      } else {
        idx
      }
    }
    BitsetC(words, _) => {
      let wi = x >> 6
      let mut s = 0
      for i = 0; i < wi; i = i + 1 {
        s = s + popcnt64(words[i])
      }
      let bit = x & 63
      let mask = if bit == 63 { 0xffffffffffffffffUL } else { (1UL << (bit + 1)) - 1UL }
      s + popcnt64(words[wi] & mask)
    }
    RunC(runs) => {
      let mut s = 0
      for i = 0; i < runs.length(); i = i + 1 {
        let r = runs[i]
        if x < r.start {
          break
        }
        let end = r.start + r.len_m1
        if x >= end {
          s = s + r.len_m1 + 1
        } else {
          s = s + (x - r.start + 1)
          break
        }
      }
      s
    }
  }
}

// Select k-th element (0-indexed)
fn Container::select16(self : Container, k : Int) -> Int {
  match self {
    ArrayC(arr) => arr[k]
    BitsetC(words, _) => {
      let mut rem = k
      for wi = 0; wi < bitset_words; wi = wi + 1 {
        let w = words[wi]
        let c = popcnt64(w)
        if rem < c {
          let mut cur = w
          for _j = 0; _j < rem; _j = _j + 1 {
            cur = cur & (cur - 1UL)
          }
          return (wi << 6) + cur.ctz()
        }
        rem = rem - c
      }
      0
    }
    RunC(runs) => {
      let mut rem = k
      for i = 0; i < runs.length(); i = i + 1 {
        let r = runs[i]
        let len = r.len_m1 + 1
        if rem < len {
          return r.start + rem
        }
        rem = rem - len
      }
      0
    }
  }
}

fn container_union(a : Container, b : Container) -> Container {
  match (a, b) {
    (ArrayC(aa), ArrayC(bb)) => {
      let out : Array[Int] = []
      let mut i = 0
      let mut j = 0
      while i < aa.length() && j < bb.length() {
        if aa[i] < bb[j] {
          out.push(aa[i])
          i = i + 1
        } else if bb[j] < aa[i] {
          out.push(bb[j])
          j = j + 1
        } else {
          out.push(aa[i])
          i = i + 1
          j = j + 1
        }
      }
      while i < aa.length() {
        out.push(aa[i])
        i = i + 1
      }
      while j < bb.length() {
        out.push(bb[j])
        j = j + 1
      }
      if out.length() <= array_max_size {
        ArrayC(out)
      } else {
        ArrayC(out).to_bitset()
      }
    }
    _ => {
      let ba = a.to_bitset()
      let bb = b.to_bitset()
      match (ba, bb) {
        (BitsetC(wa, _), BitsetC(wb, _)) => {
          let words : Array[UInt64] = Array::make(bitset_words, 0UL)
          let mut card = 0
          for i = 0; i < bitset_words; i = i + 1 {
            let w = wa[i] | wb[i]
            words[i] = w
            card = card + popcnt64(w)
          }
          BitsetC(words, { val: card }).optimize()
        }
        _ => ba
      }
    }
  }
}

fn container_intersect(a : Container, b : Container) -> Container {
  match (a, b) {
    (ArrayC(aa), ArrayC(bb)) => {
      let out : Array[Int] = []
      let mut i = 0
      let mut j = 0
      while i < aa.length() && j < bb.length() {
        if aa[i] < bb[j] {
          i = i + 1
        } else if bb[j] < aa[i] {
          j = j + 1
        } else {
          out.push(aa[i])
          i = i + 1
          j = j + 1
        }
      }
      ArrayC(out)
    }
    (ArrayC(aa), other) | (other, ArrayC(aa)) => {
      let out : Array[Int] = []
      for i = 0; i < aa.length(); i = i + 1 {
        if other.contains(aa[i]) {
          out.push(aa[i])
        }
      }
      ArrayC(out)
    }
    _ => {
      let ba = a.to_bitset()
      let bb = b.to_bitset()
      match (ba, bb) {
        (BitsetC(wa, _), BitsetC(wb, _)) => {
          let words : Array[UInt64] = Array::make(bitset_words, 0UL)
          let mut card = 0
          for i = 0; i < bitset_words; i = i + 1 {
            let w = wa[i] & wb[i]
            words[i] = w
            card = card + popcnt64(w)
          }
          BitsetC(words, { val: card }).optimize()
        }
        _ => ArrayC([])
      }
    }
  }
}

fn container_diff(a : Container, b : Container) -> Container {
  match (a, b) {
    (ArrayC(aa), other) => {
      let out : Array[Int] = []
      for i = 0; i < aa.length(); i = i + 1 {
        if !other.contains(aa[i]) {
          out.push(aa[i])
        }
      }
      ArrayC(out)
    }
    _ => {
      let ba = a.to_bitset()
      let bb = b.to_bitset()
      match (ba, bb) {
        (BitsetC(wa, _), BitsetC(wb, _)) => {
          let words : Array[UInt64] = Array::make(bitset_words, 0UL)
          let mut card = 0
          for i = 0; i < bitset_words; i = i + 1 {
            let w = wa[i] & wb[i].lnot()
            words[i] = w
            card = card + popcnt64(w)
          }
          BitsetC(words, { val: card }).optimize()
        }
        _ => ArrayC([])
      }
    }
  }
}
