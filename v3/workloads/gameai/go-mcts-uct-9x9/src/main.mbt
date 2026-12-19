///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn setup_position(
  moves : Array[Int],
  geom : BoardGeom,
  ztab : ZobristTable,
) -> GoBoard {
  let b = GoBoard::new()
  for i = 0; i < moves.length(); i = i + 1 {
    let _ = b.play_move(moves[i], geom, ztab, true)
  }
  b
}

///|
/// Run one 9x9 Go scenario: execute `num_plies` moves via MCTS-UCT+RAVE search,
/// then verify Tromp-Taylor area scoring and fold full trajectory into digest.
fn run_scenario(
  board : GoBoard,
  engine : MctsEngine,
  rng : Rng,
  num_plies : Int,
  playouts_per_move : Int,
  init_digest : UInt64,
) -> UInt64 {
  let mut h = init_digest
  for _ply = 0; _ply < num_plies; _ply = _ply + 1 {
    let (mv, wr, nodes) = engine.search(board, playouts_per_move, rng)
    let (ok, caps) = board.play_move(mv, engine.geom, engine.ztab, true)
    let wr_q = (wr * 10000.0).to_int64().reinterpret_as_uint64()
    h = fnv_mix(h, mv.to_uint64())
    h = fnv_mix(h, wr_q)
    h = fnv_mix(h, nodes.to_uint64())
    h = fnv_mix(h, caps.to_uint64())
    h = fnv_mix(h, if ok { 1UL } else { 0UL })
    h = fnv_mix(h, board.hash)
  }
  let (ba, wa, diff_x2) = board.tromp_taylor_score(engine.geom, engine.komi_x2)
  h = fnv_mix(h, ba.to_uint64())
  h = fnv_mix(h, wa.to_uint64())
  h = fnv_mix(h, diff_x2.to_int64().reinterpret_as_uint64())
  h = fnv_mix(h, board.black_captures.to_uint64())
  h = fnv_mix(h, board.white_captures.to_uint64())
  h
}

///|
pub fn benchmark() -> UInt64 {
  let geom = BoardGeom::new()
  let ztab = ZobristTable::new()
  let engine = MctsEngine::new(geom, ztab, 13, go_9x9_prior) // 6.5 komi = 13 half-points
  let rng = Rng::new(0x609A_9B9C_D1E2_F304UL)

  let mut digest = 14695981039346656037UL

  // Scenario 1: Opening Fuseki from empty 9x9 board (8 plies x 160 playouts)
  let b1 = GoBoard::new()
  digest = run_scenario(b1, engine, rng, 8, 160, digest)

  // Scenario 2: Midgame cross-cut fight around tengen (4,4) (6 plies x 180 playouts)
  // Coordinates: r*9 + c
  let midgame_moves = [
    4 * 9 + 4, // B E5
    2 * 9 + 2, // W C7
    6 * 9 + 6, // B G3
    4 * 9 + 5, // W F5
    3 * 9 + 5, // B F6
    3 * 9 + 4, // W E6
    5 * 9 + 4, // B E4
    4 * 9 + 3, // W D5
    5 * 9 + 5, // B F4
    3 * 9 + 3, // W D6
  ]
  let b2 = setup_position(midgame_moves, geom, ztab)
  digest = run_scenario(b2, engine, rng, 6, 180, digest)

  // Scenario 3: Ko-shape fight & Yose endgame (6 plies x 160 playouts)
  let ko_moves = [
    2 * 9 + 3, // B
    2 * 9 + 4, // W
    3 * 9 + 2, // B
    3 * 9 + 5, // W
    4 * 9 + 3, // B
    4 * 9 + 4, // W
    3 * 9 + 4, // B (placed inside ko mouth)
    3 * 9 + 3, // W (captures B at 3,4 -> creates simple ko at 3,4!)
    6 * 9 + 2, // B (ko threat)
    6 * 9 + 3, // W (answers ko threat)
    3 * 9 + 4, // B (retakes ko!)
    5 * 9 + 6, // W
  ]
  let b3 = setup_position(ko_moves, geom, ztab)
  digest = run_scenario(b3, engine, rng, 6, 160, digest)

  digest
}
