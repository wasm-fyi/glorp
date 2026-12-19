pub struct PuzzleSpec {
  attacker : Int
  renju : Bool
  allow_three : Bool
  max_depth : Int
  expect_win : Bool
  black_stones : Array[(Int, Int)]
  white_stones : Array[(Int, Int)]
}

pub fn load_puzzle(b : Board, p : PuzzleSpec) -> Unit {
  b.clear(p.renju)
  for i = 0; i < p.black_stones.length(); i = i + 1 {
    let (r, c) = p.black_stones[i]
    b.place(rc_to_sq(r, c), STONE_BLACK)
  }
  for i = 0; i < p.white_stones.length(); i = i + 1 {
    let (r, c) = p.white_stones[i]
    b.place(rc_to_sq(r, c), STONE_WHITE)
  }
}

pub fn build_puzzle_suite() -> Array[PuzzleSpec] {
  [
    // 1. 3-ply VCF: (7,8) forces (7,9), then (8,8) creates Double-Four fork
    {
      attacker: STONE_BLACK,
      renju: false,
      allow_three: false,
      max_depth: 5,
      expect_win: true,
      black_stones: [
        (7, 5),
        (7, 6),
        (7, 7),
        (5, 8),
        (6, 8),
        (8, 6),
        (8, 7),
        (8, 9),
      ],
      white_stones: [(7, 4), (4, 8), (8, 5)],
    },
    // 2. 5-ply VCF staircase: (7,10)->(7,11), (6,10)->(8,10), (6,7)->Double-Four
    {
      attacker: STONE_BLACK,
      renju: false,
      allow_three: false,
      max_depth: 7,
      expect_win: true,
      black_stones: [
        (7, 7),
        (7, 8),
        (7, 9),
        (4, 10),
        (5, 10),
        (6, 8),
        (6, 9),
        (4, 5),
        (5, 6),
      ],
      white_stones: [(7, 6), (3, 10), (6, 11), (3, 4)],
    },
    // 3. VCT: (7,8) Open Three -> (8,8) Four-Three fork (requires allow_three = true)
    {
      attacker: STONE_BLACK,
      renju: false,
      allow_three: true,
      max_depth: 7,
      expect_win: true,
      black_stones: [(7, 6), (7, 7), (5, 8), (6, 8), (8, 6), (8, 7)],
      white_stones: [(7, 4), (4, 8)],
    },
    // 4. White VCT under Renju rules: (6,9) Open Three -> (7,9) Four-Three fork
    {
      attacker: STONE_WHITE,
      renju: true,
      allow_three: true,
      max_depth: 7,
      expect_win: true,
      black_stones: [(3, 9), (7, 5), (5, 5)],
      white_stones: [(6, 7), (6, 8), (4, 9), (5, 9), (7, 7), (7, 8)],
    },
    // 5. Defensive refutation: White has an Open Four (2 Fives), Black has no Five -> false
    {
      attacker: STONE_BLACK,
      renju: false,
      allow_three: true,
      max_depth: 5,
      expect_win: false,
      black_stones: [(7, 6), (7, 7), (7, 8), (6, 6)],
      white_stones: [(4, 4), (4, 5), (4, 6), (4, 7), (7, 5), (7, 9)],
    },
    // 6. Renju legal Four-Three fork at (7,8) (NOT forbidden under Renju)
    {
      attacker: STONE_BLACK,
      renju: true,
      allow_three: true,
      max_depth: 5,
      expect_win: true,
      black_stones: [(7, 5), (7, 6), (7, 7), (6, 8), (5, 8)],
      white_stones: [(7, 4), (6, 6), (9, 9)],
    },
    // 7. Diagonal VCF: (8,8) forces (9,9), then (8,9) creates Double-Four (row 8 + col 9)
    {
      attacker: STONE_BLACK,
      renju: false,
      allow_three: false,
      max_depth: 7,
      expect_win: true,
      black_stones: [
        (5, 5),
        (6, 6),
        (7, 7),
        (8, 6),
        (8, 7),
        (5, 9),
        (6, 9),
        (7, 9),
      ],
      white_stones: [(4, 4), (8, 5)],
    },
    // 8. Quiet / balanced opening position with NO forced VCT win
    {
      attacker: STONE_BLACK,
      renju: true,
      allow_three: true,
      max_depth: 5,
      expect_win: false,
      black_stones: [(7, 7), (6, 8), (4, 5)],
      white_stones: [(7, 8), (6, 7), (8, 8)],
    },
  ]
}
