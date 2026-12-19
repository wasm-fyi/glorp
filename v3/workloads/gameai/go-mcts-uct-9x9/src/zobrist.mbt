///|
let board_size : Int = 9

///|
let num_points : Int = 81

///|
let pass_move : Int = 81

///|
let empty_cell : Int = 0

///|
let black_stone : Int = 1

///|
let white_stone : Int = 2

///|
fn opp_color(c : Int) -> Int {
  if c == black_stone {
    white_stone
  } else {
    black_stone
  }
}

///|
priv struct Rng {
  mut state : UInt64
}

///|
fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

///|
fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///|
fn Rng::next_int(self : Rng, bound : Int) -> Int {
  if bound <= 1 {
    return 0
  }
  (self.next_u64() % bound.to_uint64()).to_int()
}

///|
priv struct BoardGeom {
  nbr_count : FixedArray[Int]
  nbrs : FixedArray[Int] // 81 * 4
  diag_count : FixedArray[Int]
  diags : FixedArray[Int] // 81 * 4
  bit_lo : FixedArray[UInt64]
  bit_hi : FixedArray[UInt64]
}

///|
fn BoardGeom::new() -> BoardGeom {
  let nbr_count = FixedArray::make(num_points, 0)
  let nbrs = FixedArray::make(num_points * 4, 0)
  let diag_count = FixedArray::make(num_points, 0)
  let diags = FixedArray::make(num_points * 4, 0)
  let bit_lo = FixedArray::make(num_points, 0UL)
  let bit_hi = FixedArray::make(num_points, 0UL)

  for r = 0; r < board_size; r = r + 1 {
    for c = 0; c < board_size; c = c + 1 {
      let p = r * board_size + c
      if p < 64 {
        bit_lo[p] = 1UL << p
      } else {
        bit_hi[p] = 1UL << (p - 64)
      }
      let mut nc = 0
      if r > 0 {
        nbrs[p * 4 + nc] = (r - 1) * board_size + c
        nc = nc + 1
      }
      if r + 1 < board_size {
        nbrs[p * 4 + nc] = (r + 1) * board_size + c
        nc = nc + 1
      }
      if c > 0 {
        nbrs[p * 4 + nc] = r * board_size + (c - 1)
        nc = nc + 1
      }
      if c + 1 < board_size {
        nbrs[p * 4 + nc] = r * board_size + (c + 1)
        nc = nc + 1
      }
      nbr_count[p] = nc

      let mut dc = 0
      if r > 0 && c > 0 {
        diags[p * 4 + dc] = (r - 1) * board_size + (c - 1)
        dc = dc + 1
      }
      if r > 0 && c + 1 < board_size {
        diags[p * 4 + dc] = (r - 1) * board_size + (c + 1)
        dc = dc + 1
      }
      if r + 1 < board_size && c > 0 {
        diags[p * 4 + dc] = (r + 1) * board_size + (c - 1)
        dc = dc + 1
      }
      if r + 1 < board_size && c + 1 < board_size {
        diags[p * 4 + dc] = (r + 1) * board_size + (c + 1)
        dc = dc + 1
      }
      diag_count[p] = dc
    }
  }
  { nbr_count, nbrs, diag_count, diags, bit_lo, bit_hi }
}

///|
priv struct ZobristTable {
  black_keys : FixedArray[UInt64]
  white_keys : FixedArray[UInt64]
  turn_key : UInt64
}

///|
fn ZobristTable::new() -> ZobristTable {
  let rng = Rng::new(0x90B157_9A9B9C9DUL)
  let black_keys = FixedArray::make(num_points, 0UL)
  let white_keys = FixedArray::make(num_points, 0UL)
  for i = 0; i < num_points; i = i + 1 {
    let kb = rng.next_u64()
    black_keys[i] = if kb == 0UL { 1UL } else { kb }
    let kw = rng.next_u64()
    white_keys[i] = if kw == 0UL { 2UL } else { kw }
  }
  let turn_key = rng.next_u64()
  { black_keys, white_keys, turn_key }
}

///|
fn ZobristTable::stone_key(self : ZobristTable, pt : Int, color : Int) -> UInt64 {
  if color == black_stone {
    self.black_keys[pt]
  } else {
    self.white_keys[pt]
  }
}

///|
/// Open-addressed Zobrist hash set for positional superko enforcement
priv struct SuperkoSet {
  slots : FixedArray[UInt64]
  mask : Int
}

///|
fn SuperkoSet::new() -> SuperkoSet {
  { slots: FixedArray::make(512, 0UL), mask: 511 }
}

///|
fn SuperkoSet::clone(self : SuperkoSet) -> SuperkoSet {
  let copy = FixedArray::make(512, 0UL)
  for i = 0; i < 512; i = i + 1 {
    copy[i] = self.slots[i]
  }
  { slots: copy, mask: self.mask }
}

///|
fn SuperkoSet::contains(self : SuperkoSet, h : UInt64) -> Bool {
  let key = if h == 0UL { 1UL } else { h }
  let mut idx = (key & self.mask.to_uint64()).to_int()
  for _step = 0; _step < 64; _step = _step + 1 {
    let cur = self.slots[idx]
    if cur == 0UL {
      return false
    }
    if cur == key {
      return true
    }
    idx = (idx + 1) & self.mask
  }
  false
}

///|
fn SuperkoSet::insert(self : SuperkoSet, h : UInt64) -> Unit {
  let key = if h == 0UL { 1UL } else { h }
  let mut idx = (key & self.mask.to_uint64()).to_int()
  for _step = 0; _step < 64; _step = _step + 1 {
    let cur = self.slots[idx]
    if cur == 0UL || cur == key {
      self.slots[idx] = key
      return
    }
    idx = (idx + 1) & self.mask
  }
}

///|
fn popcount64(x : UInt64) -> Int {
  let mut v = x
  v = v - ((v >> 1) & 0x5555555555555555UL)
  v = (v & 0x3333333333333333UL) + ((v >> 2) & 0x3333333333333333UL)
  v = (v + (v >> 4)) & 0x0f0f0f0f0f0f0f0fUL
  ((v * 0x0101010101010101UL) >> 56).to_int()
}

///|
fn ctz64(x : UInt64) -> Int {
  if x == 0UL {
    return 64
  }
  let mut v = x
  let mut n = 0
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
