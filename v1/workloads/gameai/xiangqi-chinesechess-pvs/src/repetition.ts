import {
  BOARD_SQ, EMPTY, SIDE_RED, SIDE_BLACK,
  PT_CHARIOT, PT_CANNON, PT_HORSE, PT_SOLDIER,
  pieceSide, pieceType, sqX, sqY, makeSq, moveTo, moveCap, movePiece
} from "./types";
import {
  getSq, boardHash, sideToMove, isInCheck, isSquareAttackedBy,
  ORTHO_DX_PTR, ORTHO_DY_PTR,
  HORSE_DX_PTR, HORSE_DY_PTR, HORSE_LX_PTR, HORSE_LY_PTR
} from "./board";

export const MAX_HIST: i32 = 128;
// History record per entry (16 bytes): hash(u64), moverSide(i32), flags(i32: bit0=gaveCheck, bits1..8=chaseSq+1)
export const HIST_HASH_PTR: usize = memory.data(128 * 8);
export const HIST_META_PTR: usize = memory.data(128 * 4);

export const REP_NONE: i32 = 0;
export const REP_DRAW: i32 = 1;
export const REP_FORBIDDEN_LOSS: i32 = 2; // side to move committed perpetual check/chase
export const REP_FORBIDDEN_WIN: i32 = 3;  // opponent committed perpetual check/chase

export let histLen: i32 = 0;

export function clearHistory(): void {
  histLen = 0;
}

export function pushHistoryRoot(): void {
  store<u64>(HIST_HASH_PTR, boardHash);
  store<i32>(HIST_META_PTR, 0);
  histLen = 1;
}

// Compute highest-value unprotected enemy square attacked by piece at `sq` (used for perpetual-chase rule)
function detectChasedSquare(sq: i32, attackerSide: i32): i32 {
  const p = getSq(sq);
  if (p == EMPTY) return -1;
  const pt = pieceType(p);
  const x = sqX(sq);
  const y = sqY(sq);
  let bestSq: i32 = -1;
  let bestRank: i32 = 0;

  if (pt == PT_CHARIOT || pt == PT_CANNON) {
    for (let d: i32 = 0; d < 4; d++) {
      const dx = load<i32>(ORTHO_DX_PTR + <usize>(d << 2));
      const dy = load<i32>(ORTHO_DY_PTR + <usize>(d << 2));
      let cx = x + dx;
      let cy = y + dy;
      let jumped = false;
      while (cx >= 0 && cx < 9 && cy >= 0 && cy < 10) {
        const nsq = makeSq(cx, cy);
        const target = getSq(nsq);
        if (target != EMPTY) {
          if (pt == PT_CHARIOT || jumped) {
            if (pieceSide(target) != attackerSide) {
              const tpt = pieceType(target);
              if ((tpt == PT_CHARIOT || tpt == PT_CANNON || tpt == PT_HORSE) &&
                  !isSquareAttackedBy(nsq, attackerSide ^ 1)) {
                const rank = tpt == PT_CHARIOT ? 3 : (tpt == PT_CANNON ? 2 : 1);
                if (rank > bestRank) {
                  bestRank = rank;
                  bestSq = nsq;
                }
              }
            }
            break;
          } else {
            jumped = true;
          }
        }
        cx += dx;
        cy += dy;
      }
    }
  } else if (pt == PT_HORSE) {
    for (let d: i32 = 0; d < 8; d++) {
      const nx = x + load<i32>(HORSE_DX_PTR + <usize>(d << 2));
      const ny = y + load<i32>(HORSE_DY_PTR + <usize>(d << 2));
      if (nx < 0 || nx >= 9 || ny < 0 || ny >= 10) continue;
      const lx = x + load<i32>(HORSE_LX_PTR + <usize>(d << 2));
      const ly = y + load<i32>(HORSE_LY_PTR + <usize>(d << 2));
      if (getSq(makeSq(lx, ly)) != EMPTY) continue;
      const nsq = makeSq(nx, ny);
      const target = getSq(nsq);
      if (target != EMPTY && pieceSide(target) != attackerSide) {
        const tpt = pieceType(target);
        if ((tpt == PT_CHARIOT || tpt == PT_CANNON || tpt == PT_HORSE) &&
            !isSquareAttackedBy(nsq, attackerSide ^ 1)) {
          const rank = tpt == PT_CHARIOT ? 3 : (tpt == PT_CANNON ? 2 : 1);
          if (rank > bestRank) {
            bestRank = rank;
            bestSq = nsq;
          }
        }
      }
    }
  }
  return bestSq;
}

export function pushHistoryMove(m: u32, gaveCheck: bool): void {
  if (histLen >= MAX_HIST) return;
  const moverSide = pieceSide(movePiece(m));
  let chaseSq: i32 = -1;
  if (!gaveCheck && moveCap(m) == EMPTY) {
    chaseSq = detectChasedSquare(moveTo(m), moverSide);
  }
  const meta = (moverSide & 1) | ((gaveCheck ? 1 : 0) << 1) | ((chaseSq + 1) << 2);
  store<u64>(HIST_HASH_PTR + <usize>(histLen << 3), boardHash);
  store<i32>(HIST_META_PTR + <usize>(histLen << 2), meta);
  histLen++;
}

export function popHistory(): void {
  if (histLen > 0) histLen--;
}

// Adjudicates repetition at the current position (assumed just pushed at histLen - 1).
export function adjudicateRepetition(): i32 {
  const curIdx = histLen - 1;
  if (curIdx < 4) return REP_NONE;

  const curHash = load<u64>(HIST_HASH_PTR + <usize>(curIdx << 3));
  let prevIdx: i32 = -1;
  const minIdx = curIdx > 24 ? curIdx - 24 : 0;
  for (let i: i32 = curIdx - 2; i >= minIdx; i -= 2) {
    if (load<u64>(HIST_HASH_PTR + <usize>(i << 3)) == curHash) {
      prevIdx = i;
      break;
    }
  }
  if (prevIdx < 0) return REP_NONE;

  let redMoves: i32 = 0;
  let blackMoves: i32 = 0;
  let redChecks: i32 = 0;
  let blackChecks: i32 = 0;
  let redChases: i32 = 0;
  let blackChases: i32 = 0;

  for (let k: i32 = prevIdx + 1; k <= curIdx; k++) {
    const meta = load<i32>(HIST_META_PTR + <usize>(k << 2));
    const mover = meta & 1;
    const chk = (meta >> 1) & 1;
    const chase = (meta >> 2) - 1;
    if (mover == SIDE_RED) {
      redMoves++;
      if (chk != 0) redChecks++;
      if (chase >= 0) redChases++;
    } else {
      blackMoves++;
      if (chk != 0) blackChecks++;
      if (chase >= 0) blackChases++;
    }
  }

  const redPerpCheck = redMoves > 0 && redChecks == redMoves;
  const blackPerpCheck = blackMoves > 0 && blackChecks == blackMoves;

  if (redPerpCheck && !blackPerpCheck) {
    return sideToMove == SIDE_RED ? REP_FORBIDDEN_LOSS : REP_FORBIDDEN_WIN;
  }
  if (blackPerpCheck && !redPerpCheck) {
    return sideToMove == SIDE_BLACK ? REP_FORBIDDEN_LOSS : REP_FORBIDDEN_WIN;
  }

  const redPerpChase = redMoves > 0 && redChases == redMoves;
  const blackPerpChase = blackMoves > 0 && blackChases == blackMoves;

  if (redPerpChase && !blackPerpChase) {
    return sideToMove == SIDE_RED ? REP_FORBIDDEN_LOSS : REP_FORBIDDEN_WIN;
  }
  if (blackPerpChase && !redPerpChase) {
    return sideToMove == SIDE_BLACK ? REP_FORBIDDEN_LOSS : REP_FORBIDDEN_WIN;
  }

  return REP_DRAW;
}
