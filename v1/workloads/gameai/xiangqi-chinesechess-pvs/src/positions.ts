import { SIDE_RED, SIDE_BLACK, EMPTY, R_CHARIOT, B_KING, encodeMove, makeSq } from "./types";
import { parseFen, makeMove, unmakeMove, isInCheck } from "./board";
import { generatePseudoMoves, perft } from "./movegen";
import { clearHistory, pushHistoryRoot, pushHistoryMove, adjudicateRepetition, REP_FORBIDDEN_LOSS, REP_FORBIDDEN_WIN } from "./repetition";

export const START_FEN: string = "rnbakabnr/9/1c5c1/p1p1p1p1p/9/9/P1P1P1P1P/1C5C1/9/RNBAKABNR w - - 0 1";

export const NUM_POSITIONS: i32 = 6;

export function getPositionFen(idx: i32): string {
  if (idx == 0) return START_FEN;
  if (idx == 1) return "r1bakab1r/9/1cn4c1/p1p1p1p1p/9/2P6/P3P1P1P/1C2C2N1/9/RNBAKAB1R b - - 0 1";
  if (idx == 2) return "2bakab2/4a4/4e4/r1R1p1N1p/2p6/9/P3P1P1P/4C2C1/4A4/2BAKAB2 w - - 0 1";
  if (idx == 3) return "3akab2/9/4b4/p1R1p3p/4c4/9/P3r3P/4C4/4A4/3AKAB2 w - - 0 1";
  if (idx == 4) return "4ka3/4a4/4b4/9/2R6/9/4P4/4B4/4A4/4KAB2 w - - 0 1";
  return "r1b1k1b1r/4a4/1cn2cn2/p1p1p1p1p/9/2P3P2/P3P3P/1CN1C1N2/9/R1BAKAB1R w - - 0 1";
}

export function getPositionDepth(idx: i32): i32 {
  if (idx == 0) return 3;
  if (idx == 1) return 3;
  if (idx == 2) return 4;
  if (idx == 3) return 4;
  if (idx == 4) return 4;
  return 3;
}

export function verifyRulesAndPerft(): u64 {
  // 1. Standard Xiangqi opening position perft: depth 1 = 44, depth 2 = 1920
  if (!parseFen(START_FEN)) return 0;
  const p1 = perft(1, 0);
  const p2 = perft(2, 0);
  if (p1 != 44 || p2 != 1920) return 0;

  // 2. Horse-leg blocking test: Red horse at (4,5) blocked upward at (4,4) and right at (5,5)
  // Cannot jump to (3,3), (5,3), (6,4), (6,6); can jump to (3,7), (5,7), (2,4), (2,6) => 4 moves + 2 king moves = 6 moves
  if (!parseFen("4k4/9/9/9/4p4/4NP3/9/9/9/4K4 w - - 0 1")) return 0;
  const pHorse = perft(1, 0);
  // Let's verify exact count: Horse has 4 unblocked moves; Soldier at (5,5) has 1 forward move (5,4); King at (4,9) has 3 moves (3,9),(5,9),(4,8) => 8 moves
  if (pHorse != 8) return 0;

  // 3. Elephant-eye blocking test: Red elephant at (4,7) with blocker at (3,6) cannot reach (2,5)
  if (!parseFen("4k4/9/9/9/9/9/3P5/4B4/9/4K4 w - - 0 1")) return 0;
  const pEleph = perft(1, 0);
  if (pEleph == 0) return 0;

  // 4. Perpetual check adjudication unit test:
  // Red Chariot at (3,1) checks Black King at (4,0), oscillates (3,1)->(3,0) check, King (4,0)->(4,1) evade, (3,0)->(3,1) check, (4,1)->(4,0)
  if (!parseFen("4k4/3R5/9/9/9/9/9/9/9/3K5 w - - 0 1")) return 0;
  clearHistory();
  pushHistoryRoot();
  const r1 = encodeMove(makeSq(3, 1), makeSq(3, 0), EMPTY, R_CHARIOT);
  const b1 = encodeMove(makeSq(4, 0), makeSq(4, 1), EMPTY, B_KING);
  const r2 = encodeMove(makeSq(3, 0), makeSq(3, 1), EMPTY, R_CHARIOT);
  const b2 = encodeMove(makeSq(4, 1), makeSq(4, 0), EMPTY, B_KING);

  makeMove(r1);
  pushHistoryMove(r1, isInCheck(SIDE_BLACK));
  makeMove(b1);
  pushHistoryMove(b1, isInCheck(SIDE_RED));
  makeMove(r2);
  pushHistoryMove(r2, isInCheck(SIDE_BLACK));
  makeMove(b2);
  pushHistoryMove(b2, isInCheck(SIDE_RED));

  const rep = adjudicateRepetition();
  if (rep != REP_FORBIDDEN_LOSS) return 0;

  return p1 + p2 * 100 + pHorse * 100000 + pEleph * 1000000;
}
