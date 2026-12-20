fn add_alldiff_pairs(cons : Array[ConstraintKind], vars : Array[Int]) -> Unit {
  for i = 0; i < vars.length(); i = i + 1 {
    for j = i + 1; j < vars.length(); j = j + 1 {
      cons.push(Neq(vars[i], vars[j]))
    }
  }
}

/// SEND + MORE = MONEY (8 letters + 4 carries, ordered so CBJ jumps over carries)
pub fn build_send_more_money() -> CspPuzzle {
  // Variables: 0:S, 1:E, 2:N, 3:D, 4:M, 5:O, 6:R, 7:Y, 8:c1, 9:c2, 10:c3, 11:c4
  let d09 = 0x3FFU
  let d19 = 0x3FEU
  let d01 = 0x3U
  let init_doms = [d19, d09, d09, d09, d19, d09, d09, d09, d01, d01, d01, d01]
  let cons : Array[ConstraintKind] = []
  add_alldiff_pairs(cons, [0, 1, 2, 3, 4, 5, 6, 7])
  // D + E = Y + 10*c1
  cons.push(ColAdd(-1, 3, 1, 7, 8))
  // c1 + N + R = E + 10*c2
  cons.push(ColAdd(8, 2, 6, 1, 9))
  // c2 + E + O = N + 10*c3
  cons.push(ColAdd(9, 1, 5, 2, 10))
  // c3 + S + M = O + 10*c4
  cons.push(ColAdd(10, 0, 4, 5, 11))
  // c4 = M  => c4 - M == 0
  cons.push(EqOffset(11, 4, 0))
  { id: 1, n_vars: 12, init_doms, constraints: cons }
}

/// BASE + BALL = GAMES
pub fn build_base_ball_games() -> CspPuzzle {
  // 0:B, 1:A, 2:S, 3:E, 4:L, 5:G, 6:M, 7:c1, 8:c2, 9:c3, 10:c4
  let d09 = 0x3FFU
  let d19 = 0x3FEU
  let d01 = 0x3U
  let init_doms = [d19, d09, d09, d09, d09, d19, d09, d01, d01, d01, d01]
  let cons : Array[ConstraintKind] = []
  add_alldiff_pairs(cons, [0, 1, 2, 3, 4, 5, 6])
  // E + L = S + 10*c1
  cons.push(ColAdd(-1, 3, 4, 2, 7))
  // c1 + S + L = E + 10*c2
  cons.push(ColAdd(7, 2, 4, 3, 8))
  // c2 + A + A = M + 10*c3
  cons.push(ColAdd(8, 1, 1, 6, 9))
  // c3 + B + B = A + 10*c4
  cons.push(ColAdd(9, 0, 0, 1, 10))
  // c4 = G
  cons.push(EqOffset(10, 5, 0))
  { id: 2, n_vars: 11, init_doms, constraints: cons }
}

/// CROSS + ROADS = DANGER
pub fn build_cross_roads_danger() -> CspPuzzle {
  // 0:C, 1:R, 2:O, 3:S, 4:A, 5:D, 6:N, 7:G, 8:E, 9..13:c1..c5
  let d09 = 0x3FFU
  let d19 = 0x3FEU
  let d01 = 0x3U
  let init_doms = [d19, d19, d09, d09, d09, d19, d09, d09, d09, d01, d01, d01, d01, d01]
  let cons : Array[ConstraintKind] = []
  add_alldiff_pairs(cons, [0, 1, 2, 3, 4, 5, 6, 7, 8])
  // S + S = R + 10*c1
  cons.push(ColAdd(-1, 3, 3, 1, 9))
  // c1 + S + D = E + 10*c2
  cons.push(ColAdd(9, 3, 5, 8, 10))
  // c2 + O + A = G + 10*c3
  cons.push(ColAdd(10, 2, 4, 7, 11))
  // c3 + R + O = N + 10*c4
  cons.push(ColAdd(11, 1, 2, 6, 12))
  // c4 + C + R = A + 10*c5
  cons.push(ColAdd(12, 0, 1, 4, 13))
  // c5 = D
  cons.push(EqOffset(13, 5, 0))
  { id: 3, n_vars: 14, init_doms, constraints: cons }
}

/// DONALD + GERALD = ROBERT
pub fn build_donald_gerald_robert() -> CspPuzzle {
  // 0:D, 1:O, 2:N, 3:A, 4:L, 5:G, 6:E, 7:R, 8:B, 9:T, 10..14:c1..c5
  let d09 = 0x3FFU
  let d19 = 0x3FEU
  let d01 = 0x3U
  let init_doms = [d19, d09, d09, d09, d09, d19, d09, d19, d09, d09, d01, d01, d01, d01, d01]
  let cons : Array[ConstraintKind] = []
  add_alldiff_pairs(cons, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
  // D + D = T + 10*c1
  cons.push(ColAdd(-1, 0, 0, 9, 10))
  // c1 + L + L = R + 10*c2
  cons.push(ColAdd(10, 4, 4, 7, 11))
  // c2 + A + A = E + 10*c3
  cons.push(ColAdd(11, 3, 3, 6, 12))
  // c3 + N + R = B + 10*c4
  cons.push(ColAdd(12, 2, 7, 8, 13))
  // c4 + O + E = O + 10*c5
  cons.push(ColAdd(13, 1, 6, 1, 14))
  // c5 + D + G = R
  cons.push(ColAdd(14, 0, 5, 7, -1))
  { id: 4, n_vars: 15, init_doms, constraints: cons }
}

/// Classic Zebra / 5-House Logic Puzzle (25 variables, house indices 0..4)
pub fn build_zebra_puzzle() -> CspPuzzle {
  // Colors: 0:Red, 1:Green, 2:Ivory, 3:Yellow, 4:Blue
  // Nations: 5:English, 6:Spaniard, 7:Ukrainian, 8:Norwegian, 9:Japanese
  // Drinks: 10:Coffee, 11:Tea, 12:Milk, 13:OJ, 14:Water
  // Smokes: 15:OldGold, 16:Kools, 17:Chesterfields, 18:LuckyStrike, 19:Parliaments
  // Pets: 20:Dog, 21:Snails, 22:Fox, 23:Horse, 24:Zebra
  let d04 = 0x1FU
  let init_doms = Array::make(25, d04)
  // Unary clues:
  // Milk in middle house (2)
  init_doms[12] = 1U << 2
  // Norwegian in first house (0)
  init_doms[8] = 1U << 0

  let cons : Array[ConstraintKind] = []
  add_alldiff_pairs(cons, [0, 1, 2, 3, 4])
  add_alldiff_pairs(cons, [5, 6, 7, 8, 9])
  add_alldiff_pairs(cons, [10, 11, 12, 13, 14])
  add_alldiff_pairs(cons, [15, 16, 17, 18, 19])
  add_alldiff_pairs(cons, [20, 21, 22, 23, 24])

  // Binary clues
  cons.push(EqOffset(5, 0, 0))   // English == Red
  cons.push(EqOffset(6, 20, 0))  // Spaniard == Dog
  cons.push(EqOffset(10, 1, 0))  // Coffee == Green
  cons.push(EqOffset(7, 11, 0))  // Ukrainian == Tea
  cons.push(EqOffset(1, 2, 1))   // Green is immediately right of Ivory
  cons.push(EqOffset(15, 21, 0)) // OldGold == Snails
  cons.push(EqOffset(16, 3, 0))  // Kools == Yellow
  cons.push(Adj(17, 22))         // Chesterfields next to Fox
  cons.push(Adj(16, 23))         // Kools next to Horse
  cons.push(EqOffset(18, 13, 0)) // LuckyStrike == OJ
  cons.push(EqOffset(9, 19, 0))  // Japanese == Parliaments
  cons.push(Adj(8, 4))           // Norwegian next to Blue

  { id: 5, n_vars: 25, init_doms, constraints: cons }
}
