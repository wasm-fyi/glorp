pub const BOARD_N : Int = 15

pub const BOARD_CELLS : Int = 225

pub const STONE_EMPTY : Int = 0

pub const STONE_BLACK : Int = 1

pub const STONE_WHITE : Int = 2

pub struct Board {
  cells : FixedArray[Int]
  zobrist : FixedArray[UInt64]
  mut zhash : UInt64
  mut stone_count : Int
  mut renju_rules : Bool
}

fn splitmix64_b(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn Board::new(renju : Bool) -> Board {
  let cells = FixedArray::make(BOARD_CELLS, STONE_EMPTY)
  let zobrist = FixedArray::make(BOARD_CELLS * 3, 0UL)
  let mut s = 0x5EED151520260001UL
  for i = 0; i < BOARD_CELLS * 3; i = i + 1 {
    s = splitmix64_b(s)
    zobrist[i] = s
  }
  { cells, zobrist, zhash: 0UL, stone_count: 0, renju_rules: renju }
}

pub fn Board::clear(self : Board, renju : Bool) -> Unit {
  for i = 0; i < BOARD_CELLS; i = i + 1 {
    self.cells[i] = STONE_EMPTY
  }
  self.zhash = 0UL
  self.stone_count = 0
  self.renju_rules = renju
}

pub fn rc_to_sq(r : Int, c : Int) -> Int {
  r * BOARD_N + c
}

pub fn sq_row(sq : Int) -> Int {
  sq / BOARD_N
}

pub fn sq_col(sq : Int) -> Int {
  sq % BOARD_N
}

pub fn opponent_of(color : Int) -> Int {
  if color == STONE_BLACK {
    STONE_WHITE
  } else {
    STONE_BLACK
  }
}

pub fn Board::place(self : Board, sq : Int, color : Int) -> Unit {
  let old = self.cells[sq]
  if old != STONE_EMPTY {
    self.zhash = self.zhash ^ self.zobrist[sq * 3 + old]
  }
  self.cells[sq] = color
  if color != STONE_EMPTY {
    self.zhash = self.zhash ^ self.zobrist[sq * 3 + color]
    if old == STONE_EMPTY {
      self.stone_count = self.stone_count + 1
    }
  } else if old != STONE_EMPTY {
    self.stone_count = self.stone_count - 1
  }
}

/// Extracts a 9-cell window [-4..+4] centered at (r, c) along axis d (0:H, 1:V, 2:D1, 3:D2)
/// as two 9-bit bitmasks (own_mask, blocked_mask) where center bit 4 is forced to `who`.
pub fn extract_axis_bitmasks(
  b : Board,
  r : Int,
  c : Int,
  d : Int,
  who : Int,
) -> (Int, Int) {
  let dr = if d == 0 { 0 } else if d == 1 { 1 } else if d == 2 { 1 } else { 1 }
  let dc = if d == 0 { 1 } else if d == 1 { 0 } else if d == 2 { 1 } else { -1 }
  let mut own_mask = 1 << 4
  let mut blk_mask = 0
  for step = -4; step <= 4; step = step + 1 {
    if step == 0 {
      continue
    }
    let bit = 1 << (step + 4)
    let nr = r + step * dr
    let nc = c + step * dc
    if nr < 0 || nr >= BOARD_N || nc < 0 || nc >= BOARD_N {
      blk_mask = blk_mask | bit
    } else {
      let cell = b.cells[nr * BOARD_N + nc]
      if cell == who {
        own_mask = own_mask | bit
      } else if cell != STONE_EMPTY {
        blk_mask = blk_mask | bit
      }
    }
  }
  (own_mask, blk_mask)
}

/// Counts contiguous stones through (r, c) along axis d if `who` is placed at (r, c).
pub fn count_line_len(b : Board, r : Int, c : Int, d : Int, who : Int) -> Int {
  let dr = if d == 0 { 0 } else if d == 1 { 1 } else if d == 2 { 1 } else { 1 }
  let dc = if d == 0 { 1 } else if d == 1 { 0 } else if d == 2 { 1 } else { -1 }
  let mut cnt = 1
  for dir_sign = -1; dir_sign <= 1; dir_sign = dir_sign + 2 {
    let mut nr = r + dir_sign * dr
    let mut nc = c + dir_sign * dc
    while nr >= 0 && nr < BOARD_N && nc >= 0 && nc < BOARD_N {
      if b.cells[nr * BOARD_N + nc] == who {
        cnt = cnt + 1
        nr = nr + dir_sign * dr
        nc = nc + dir_sign * dc
      } else {
        break
      }
    }
  }
  cnt
}

/// Checks if any stone of `who` currently has 5 in a row (or >=5 in Gomoku).
pub fn has_five_in_row(b : Board, who : Int) -> Bool {
  for r = 0; r < BOARD_N; r = r + 1 {
    for c = 0; c < BOARD_N; c = c + 1 {
      let sq = r * BOARD_N + c
      if b.cells[sq] != who {
        continue
      }
      for d = 0; d < 4; d = d + 1 {
        let len = count_line_len(b, r, c, d, who)
        if b.renju_rules && who == STONE_BLACK {
          if len == 5 {
            return true
          }
        } else if len >= 5 {
          return true
        }
      }
    }
  }
  false
}
