///|
/// 9x9 Go Board with Union-Find stone chains, 81-bit incremental liberty bitsets,
/// Zobrist superko tracking, and Tromp-Taylor area scoring.
priv struct GoBoard {
  stones : FixedArray[Int]
  parent : FixedArray[Int]
  chain_size : FixedArray[Int]
  chain_next : FixedArray[Int]
  lib_lo : FixedArray[UInt64]
  lib_hi : FixedArray[UInt64]
  mut to_play : Int
  mut ko_point : Int
  mut last_move : Int
  mut passes : Int
  mut move_count : Int
  mut black_captures : Int
  mut white_captures : Int
  mut hash : UInt64
  history : SuperkoSet
}

///|
fn GoBoard::new() -> GoBoard {
  let parent = FixedArray::make(num_points, 0)
  let chain_next = FixedArray::make(num_points, 0)
  for i = 0; i < num_points; i = i + 1 {
    parent[i] = i
    chain_next[i] = i
  }
  let hist = SuperkoSet::new()
  hist.insert(0xA5A5A5A5A5A5A5A5UL)
  {
    stones: FixedArray::make(num_points, empty_cell),
    parent,
    chain_size: FixedArray::make(num_points, 0),
    chain_next,
    lib_lo: FixedArray::make(num_points, 0UL),
    lib_hi: FixedArray::make(num_points, 0UL),
    to_play: black_stone,
    ko_point: -1,
    last_move: -1,
    passes: 0,
    move_count: 0,
    black_captures: 0,
    white_captures: 0,
    hash: 0xA5A5A5A5A5A5A5A5UL,
    history: hist,
  }
}

///|
fn GoBoard::clone(self : GoBoard, copy_history : Bool) -> GoBoard {
  let stones = FixedArray::make(num_points, 0)
  let parent = FixedArray::make(num_points, 0)
  let chain_size = FixedArray::make(num_points, 0)
  let chain_next = FixedArray::make(num_points, 0)
  let lib_lo = FixedArray::make(num_points, 0UL)
  let lib_hi = FixedArray::make(num_points, 0UL)
  for i = 0; i < num_points; i = i + 1 {
    stones[i] = self.stones[i]
    parent[i] = self.parent[i]
    chain_size[i] = self.chain_size[i]
    chain_next[i] = self.chain_next[i]
    lib_lo[i] = self.lib_lo[i]
    lib_hi[i] = self.lib_hi[i]
  }
  let history = if copy_history { self.history.clone() } else { SuperkoSet::new() }
  {
    stones,
    parent,
    chain_size,
    chain_next,
    lib_lo,
    lib_hi,
    to_play: self.to_play,
    ko_point: self.ko_point,
    last_move: self.last_move,
    passes: self.passes,
    move_count: self.move_count,
    black_captures: self.black_captures,
    white_captures: self.white_captures,
    hash: self.hash,
    history,
  }
}

///|
fn GoBoard::find_root(self : GoBoard, pt : Int) -> Int {
  let mut r = pt
  while self.parent[r] != r {
    r = self.parent[r]
  }
  let mut cur = pt
  while cur != r {
    let nxt = self.parent[cur]
    self.parent[cur] = r
    cur = nxt
  }
  r
}

///|
fn GoBoard::chain_liberties(self : GoBoard, root : Int) -> Int {
  popcount64(self.lib_lo[root]) + popcount64(self.lib_hi[root])
}

///|
fn GoBoard::single_liberty(self : GoBoard, root : Int) -> Int {
  let lo = self.lib_lo[root]
  if lo != 0UL {
    return ctz64(lo)
  }
  let hi = self.lib_hi[root]
  if hi != 0UL {
    return 64 + ctz64(hi)
  }
  -1
}

///|
fn GoBoard::merge_chains(self : GoBoard, a : Int, b : Int) -> Int {
  let mut ra = self.find_root(a)
  let mut rb = self.find_root(b)
  if ra == rb {
    return ra
  }
  if self.chain_size[ra] < self.chain_size[rb] {
    let tmp = ra
    ra = rb
    rb = tmp
  }
  self.parent[rb] = ra
  self.chain_size[ra] = self.chain_size[ra] + self.chain_size[rb]
  self.lib_lo[ra] = self.lib_lo[ra] | self.lib_lo[rb]
  self.lib_hi[ra] = self.lib_hi[ra] | self.lib_hi[rb]
  // Splice circular linked lists of stones in O(1)
  let na = self.chain_next[ra]
  self.chain_next[ra] = self.chain_next[rb]
  self.chain_next[rb] = na
  ra
}

///|
fn GoBoard::remove_chain(
  self : GoBoard,
  root : Int,
  geom : BoardGeom,
  ztab : ZobristTable,
) -> (Int, Int) {
  let color = self.stones[root]
  let opp = opp_color(color)
  let mut count = 0
  let mut last_removed = root

  // Walk circular list of stones in chain, clearing stones and restoring neighbor liberties
  let mut cur = root
  while true {
    let nxt = self.chain_next[cur]
    self.stones[cur] = empty_cell
    self.parent[cur] = cur
    self.chain_size[cur] = 0
    self.chain_next[cur] = cur
    self.lib_lo[cur] = 0UL
    self.lib_hi[cur] = 0UL
    self.hash = self.hash ^ ztab.stone_key(cur, color)

    let b_lo = geom.bit_lo[cur]
    let b_hi = geom.bit_hi[cur]
    let nc = geom.nbr_count[cur]
    for k = 0; k < nc; k = k + 1 {
      let nb = geom.nbrs[cur * 4 + k]
      if self.stones[nb] == opp {
        let nr = self.find_root(nb)
        self.lib_lo[nr] = self.lib_lo[nr] | b_lo
        self.lib_hi[nr] = self.lib_hi[nr] | b_hi
      }
    }
    last_removed = cur
    count = count + 1
    if nxt == root {
      break
    }
    cur = nxt
  }
  (count, last_removed)
}

///|
/// Check whether `pt` is a true eye for `color` (avoid filling own eyes in playouts).
fn GoBoard::is_true_eye(self : GoBoard, pt : Int, color : Int, geom : BoardGeom) -> Bool {
  if self.stones[pt] != empty_cell {
    return false
  }
  let nc = geom.nbr_count[pt]
  for k = 0; k < nc; k = k + 1 {
    let nb = geom.nbrs[pt * 4 + k]
    if self.stones[nb] != color {
      return false
    }
  }
  let dc = geom.diag_count[pt]
  let opp = opp_color(color)
  let mut opp_diag = 0
  for k = 0; k < dc; k = k + 1 {
    let dg = geom.diags[pt * 4 + k]
    if self.stones[dg] == opp {
      opp_diag = opp_diag + 1
    }
  }
  if dc == 4 {
    opp_diag <= 1
  } else {
    opp_diag == 0
  }
}

///|
/// Fast legality check (simple ko + suicide). Optionally checks positional superko via Zobrist.
fn GoBoard::is_legal_play(
  self : GoBoard,
  pt : Int,
  geom : BoardGeom,
  ztab : ZobristTable,
  check_superko : Bool,
) -> Bool {
  if pt == pass_move {
    return true
  }
  if pt < 0 || pt >= num_points || self.stones[pt] != empty_cell {
    return false
  }
  if pt == self.ko_point {
    return false
  }
  let color = self.to_play
  let opp = opp_color(color)
  let b_lo = geom.bit_lo[pt]
  let b_hi = geom.bit_hi[pt]
  let nc = geom.nbr_count[pt]

  let mut has_liberty_or_capture = false
  let mut captures_any = false
  for k = 0; k < nc; k = k + 1 {
    let nb = geom.nbrs[pt * 4 + k]
    let st = self.stones[nb]
    if st == empty_cell {
      has_liberty_or_capture = true
    } else if st == color {
      let nr = self.find_root(nb)
      if ((self.lib_lo[nr] & (b_lo ^ 0xFFFFFFFFFFFFFFFFUL)) | (self.lib_hi[nr] & (b_hi ^ 0xFFFFFFFFFFFFFFFFUL))) != 0UL {
        has_liberty_or_capture = true
      }
    } else if st == opp {
      let nr = self.find_root(nb)
      if ((self.lib_lo[nr] & (b_lo ^ 0xFFFFFFFFFFFFFFFFUL)) | (self.lib_hi[nr] & (b_hi ^ 0xFFFFFFFFFFFFFFFFUL))) == 0UL {
        has_liberty_or_capture = true
        captures_any = true
      }
    }
  }
  if !has_liberty_or_capture {
    return false
  }
  if check_superko {
    // Compute exact post-move Zobrist hash (fast path when no captures, exact clone when capturing)
    let next_hash = if !captures_any {
      self.hash ^ ztab.stone_key(pt, color)
    } else {
      let probe = self.clone(false)
      let _ = probe.play_move(pt, geom, ztab, false)
      probe.hash
    }
    if self.history.contains(next_hash) {
      return false
    }
  }
  true
}

///|
/// Execute a move on the board. Returns (success, captured_stones) via Wasm multi-value.
fn GoBoard::play_move(
  self : GoBoard,
  pt : Int,
  geom : BoardGeom,
  ztab : ZobristTable,
  record_history : Bool,
) -> (Bool, Int) {
  let color = self.to_play
  let opp = opp_color(color)

  if pt == pass_move {
    self.ko_point = -1
    self.last_move = pass_move
    self.passes = self.passes + 1
    self.move_count = self.move_count + 1
    self.to_play = opp
    return (true, 0)
  }

  if pt < 0 || pt >= num_points || self.stones[pt] != empty_cell || pt == self.ko_point {
    return (false, 0)
  }

  // Place stone as singleton chain
  self.stones[pt] = color
  self.parent[pt] = pt
  self.chain_size[pt] = 1
  self.chain_next[pt] = pt
  self.lib_lo[pt] = 0UL
  self.lib_hi[pt] = 0UL

  let b_lo = geom.bit_lo[pt]
  let b_hi = geom.bit_hi[pt]
  let not_lo = b_lo ^ 0xFFFFFFFFFFFFFFFFUL
  let not_hi = b_hi ^ 0xFFFFFFFFFFFFFFFFUL

  let nc = geom.nbr_count[pt]
  for k = 0; k < nc; k = k + 1 {
    let nb = geom.nbrs[pt * 4 + k]
    let st = self.stones[nb]
    if st == empty_cell {
      self.lib_lo[pt] = self.lib_lo[pt] | geom.bit_lo[nb]
      self.lib_hi[pt] = self.lib_hi[pt] | geom.bit_hi[nb]
    }
  }

  self.hash = self.hash ^ ztab.stone_key(pt, color)

  // Clear pt from adjacent chain liberty bitsets, capture dead opponent chains, merge friendly chains
  let mut my_root = pt
  let mut total_captured = 0
  let mut single_cap_pt = -1

  for k = 0; k < nc; k = k + 1 {
    let nb = geom.nbrs[pt * 4 + k]
    let st = self.stones[nb]
    if st == opp {
      let nr = self.find_root(nb)
      self.lib_lo[nr] = self.lib_lo[nr] & not_lo
      self.lib_hi[nr] = self.lib_hi[nr] & not_hi
      if self.lib_lo[nr] == 0UL && self.lib_hi[nr] == 0UL {
        let (cap_cnt, cap_pt) = self.remove_chain(nr, geom, ztab)
        total_captured = total_captured + cap_cnt
        single_cap_pt = cap_pt
      }
    } else if st == color {
      let nr = self.find_root(nb)
      self.lib_lo[nr] = self.lib_lo[nr] & not_lo
      self.lib_hi[nr] = self.lib_hi[nr] & not_hi
      my_root = self.merge_chains(my_root, nr)
    }
  }

  // Ensure pt itself is not marked as a liberty of my_root
  self.lib_lo[my_root] = self.lib_lo[my_root] & not_lo
  self.lib_hi[my_root] = self.lib_hi[my_root] & not_hi

  // Check suicide (should be prevented by is_legal_play, but guarded here)
  if self.lib_lo[my_root] == 0UL && self.lib_hi[my_root] == 0UL {
    let _ = self.remove_chain(my_root, geom, ztab)
    return (false, 0)
  }

  // Simple ko detection: exactly 1 stone captured, placed chain has size 1 and exactly 1 liberty
  if total_captured == 1 && self.chain_size[my_root] == 1 && self.chain_liberties(my_root) == 1 {
    self.ko_point = single_cap_pt
  } else {
    self.ko_point = -1
  }

  if color == black_stone {
    self.black_captures = self.black_captures + total_captured
  } else {
    self.white_captures = self.white_captures + total_captured
  }

  self.last_move = pt
  self.passes = 0
  self.move_count = self.move_count + 1
  self.to_play = opp

  self.hash = self.hash ^ ztab.turn_key
  if record_history {
    self.history.insert(self.hash)
  }
  (true, total_captured)
}

///|
/// Exact Tromp-Taylor area scoring (Chinese rules).
/// Returns (black_area, white_area, black_minus_white_x2_minus_komi_x2) via multi-value.
fn GoBoard::tromp_taylor_score(
  self : GoBoard,
  geom : BoardGeom,
  komi_x2 : Int,
) -> (Int, Int, Int) {
  let visited = FixedArray::make(num_points, false)
  let queue : @deque.Deque[Int] = @deque.Deque::new(capacity=81)
  let mut black_area = 0
  let mut white_area = 0

  for i = 0; i < num_points; i = i + 1 {
    let st = self.stones[i]
    if st == black_stone {
      black_area = black_area + 1
    } else if st == white_stone {
      white_area = white_area + 1
    } else if !visited[i] {
      visited[i] = true
      queue.push_back(i)
      let mut region_size = 0
      let mut reach_black = false
      let mut reach_white = false

      while !queue.is_empty() {
        let cur = match queue.pop_front() {
          Some(v) => v
          None => break
        }
        region_size = region_size + 1
        let nc = geom.nbr_count[cur]
        for k = 0; k < nc; k = k + 1 {
          let nb = geom.nbrs[cur * 4 + k]
          let nst = self.stones[nb]
          if nst == black_stone {
            reach_black = true
          } else if nst == white_stone {
            reach_white = true
          } else if !visited[nb] {
            visited[nb] = true
            queue.push_back(nb)
          }
        }
      }
      if reach_black && !reach_white {
        black_area = black_area + region_size
      } else if reach_white && !reach_black {
        white_area = white_area + region_size
      }
    }
  }
  let diff_x2 = (black_area - white_area) * 2 - komi_x2
  (black_area, white_area, diff_x2)
}
