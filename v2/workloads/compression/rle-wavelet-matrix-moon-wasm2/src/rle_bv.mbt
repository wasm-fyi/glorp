// ============================================================================
// Run-Length Compressed BitVector with Block-Sampled Prefix Offsets (WasmGC)
// ============================================================================

let rle_block_runs : Int = 16

priv struct RleBitVec {
  n : Int
  first_bit : Int
  run_lens : Array[Int]
  block_pos : Array[Int]
  block_ones : Array[Int]
  total_ones : Int
  total_zeros : Int
}

fn RleBitVec::from_bits(bits : Array[Int]) -> RleBitVec {
  let n = bits.length()
  if n == 0 {
    return {
      n: 0,
      first_bit: 0,
      run_lens: [],
      block_pos: [0],
      block_ones: [0],
      total_ones: 0,
      total_zeros: 0,
    }
  }
  let first_bit = bits[0] & 1
  let run_lens : Array[Int] = []
  let block_pos : Array[Int] = []
  let block_ones : Array[Int] = []

  let mut cur_bit = first_bit
  let mut cur_len = 0
  let mut total_ones = 0

  for i = 0; i < n; i = i + 1 {
    let b = bits[i] & 1
    if b == 1 {
      total_ones = total_ones + 1
    }
    if b == cur_bit {
      cur_len = cur_len + 1
    } else {
      run_lens.push(cur_len)
      cur_bit = b
      cur_len = 1
    }
  }
  run_lens.push(cur_len)

  // Build superblock prefix samples every rle_block_runs runs
  let mut pos = 0
  let mut ones = 0
  let mut bit = first_bit
  for r = 0; r < run_lens.length(); r = r + 1 {
    if r % rle_block_runs == 0 {
      block_pos.push(pos)
      block_ones.push(ones)
    }
    let len = run_lens[r]
    if bit == 1 {
      ones = ones + len
    }
    pos = pos + len
    bit = 1 - bit
  }

  {
    n,
    first_bit,
    run_lens,
    block_pos,
    block_ones,
    total_ones,
    total_zeros: n - total_ones,
  }
}

fn RleBitVec::run_bit(self : RleBitVec, run_idx : Int) -> Int {
  if (run_idx & 1) == 0 {
    self.first_bit
  } else {
    1 - self.first_bit
  }
}

// Find largest block index b where block_pos[b] <= i
fn RleBitVec::find_block_by_pos(self : RleBitVec, i : Int) -> Int {
  let mut lo = 0
  let mut hi = self.block_pos.length() - 1
  while lo < hi {
    let mid = (lo + hi + 1) >> 1
    if self.block_pos[mid] <= i {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  lo
}

fn RleBitVec::access(self : RleBitVec, i : Int) -> Int {
  if i < 0 || i >= self.n {
    return 0
  }
  let blk = self.find_block_by_pos(i)
  let mut pos = self.block_pos[blk]
  let mut r = blk * rle_block_runs
  while r < self.run_lens.length() {
    let len = self.run_lens[r]
    if pos + len > i {
      return self.run_bit(r)
    }
    pos = pos + len
    r = r + 1
  }
  0
}

// Number of 1s in [0, i)
fn RleBitVec::rank1(self : RleBitVec, i : Int) -> Int {
  if i <= 0 {
    return 0
  }
  if i >= self.n {
    return self.total_ones
  }
  let blk = self.find_block_by_pos(i)
  let mut pos = self.block_pos[blk]
  let mut ones = self.block_ones[blk]
  let mut r = blk * rle_block_runs
  while r < self.run_lens.length() {
    let len = self.run_lens[r]
    let b = self.run_bit(r)
    if pos + len >= i {
      if b == 1 {
        ones = ones + (i - pos)
      }
      return ones
    }
    if b == 1 {
      ones = ones + len
    }
    pos = pos + len
    r = r + 1
  }
  ones
}

fn RleBitVec::rank0(self : RleBitVec, i : Int) -> Int {
  if i <= 0 {
    return 0
  }
  let clamped = if i > self.n { self.n } else { i }
  clamped - self.rank1(clamped)
}

// Position of k-th 1 (0-indexed), or -1 if out of range
fn RleBitVec::select1(self : RleBitVec, k : Int) -> Int {
  if k < 0 || k >= self.total_ones {
    return -1
  }
  let mut lo = 0
  let mut hi = self.block_ones.length() - 1
  while lo < hi {
    let mid = (lo + hi + 1) >> 1
    if self.block_ones[mid] <= k {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  let mut pos = self.block_pos[lo]
  let mut ones = self.block_ones[lo]
  let mut r = lo * rle_block_runs
  while r < self.run_lens.length() {
    let len = self.run_lens[r]
    if self.run_bit(r) == 1 {
      if ones + len > k {
        return pos + (k - ones)
      }
      ones = ones + len
    }
    pos = pos + len
    r = r + 1
  }
  -1
}

// Position of k-th 0 (0-indexed), or -1 if out of range
fn RleBitVec::select0(self : RleBitVec, k : Int) -> Int {
  if k < 0 || k >= self.total_zeros {
    return -1
  }
  let mut lo = 0
  let mut hi = self.block_pos.length() - 1
  while lo < hi {
    let mid = (lo + hi + 1) >> 1
    let z = self.block_pos[mid] - self.block_ones[mid]
    if z <= k {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  let mut pos = self.block_pos[lo]
  let mut zeros = pos - self.block_ones[lo]
  let mut r = lo * rle_block_runs
  while r < self.run_lens.length() {
    let len = self.run_lens[r]
    if self.run_bit(r) == 0 {
      if zeros + len > k {
        return pos + (k - zeros)
      }
      zeros = zeros + len
    }
    pos = pos + len
    r = r + 1
  }
  -1
}
