import {
  BOARD_SQ, EMPTY, SIDE_RED, SIDE_BLACK, MAX_MOVES,
  PT_KING, PT_ADVISOR, PT_ELEPHANT, PT_HORSE, PT_CHARIOT, PT_CANNON, PT_SOLDIER,
  encodeMove, pieceSide, pieceType, sqX, sqY, makeSq,
  moveFrom, moveTo, moveCap, movePiece
} from "./types";
import {
  getSq, sideToMove, makeMove, unmakeMove, isInCheck, isKingFacing,
  ORTHO_DX_PTR, ORTHO_DY_PTR, DIAG_DX_PTR, DIAG_DY_PTR,
  HORSE_DX_PTR, HORSE_DY_PTR, HORSE_LX_PTR, HORSE_LY_PTR,
  ELEPH_DX_PTR, ELEPH_DY_PTR, ELEPH_EX_PTR, ELEPH_EY_PTR
} from "./board";

export const MOVE_LIST_PTR: usize = memory.data(34 * MAX_MOVES * 4); // per-ply move buffer (34 plies * 128 moves)
export const SCORE_LIST_PTR: usize = memory.data(34 * MAX_MOVES * 4);

const MVV_VALS_PTR: usize = memory.data<i32>([0, 1000, 20, 20, 40, 90, 45, 10]);

@inline
function inPalace(x: i32, y: i32, side: i32): bool {
  if (x < 3 || x > 5) return false;
  return side == SIDE_RED ? (y >= 7 && y <= 9) : (y >= 0 && y <= 2);
}

@inline
function inOwnHalf(y: i32, side: i32): bool {
  return side == SIDE_RED ? y >= 5 : y <= 4;
}

export function generatePseudoMoves(ply: i32, capturesOnly: bool): i32 {
  const base = MOVE_LIST_PTR + <usize>(ply * MAX_MOVES * 4);
  let count: i32 = 0;
  const side = sideToMove;

  for (let sq: i32 = 0; sq < BOARD_SQ; sq++) {
    const p = getSq(sq);
    if (p == EMPTY || pieceSide(p) != side) continue;
    const pt = pieceType(p);
    const x = sqX(sq);
    const y = sqY(sq);

    if (pt == PT_KING) {
      for (let d: i32 = 0; d < 4; d++) {
        const nx = x + load<i32>(ORTHO_DX_PTR + <usize>(d << 2));
        const ny = y + load<i32>(ORTHO_DY_PTR + <usize>(d << 2));
        if (!inPalace(nx, ny, side)) continue;
        const nsq = makeSq(nx, ny);
        const target = getSq(nsq);
        if (target != EMPTY && pieceSide(target) == side) continue;
        if (capturesOnly && target == EMPTY) continue;
        store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, target, p));
        count++;
      }
    } else if (pt == PT_ADVISOR) {
      for (let d: i32 = 0; d < 4; d++) {
        const nx = x + load<i32>(DIAG_DX_PTR + <usize>(d << 2));
        const ny = y + load<i32>(DIAG_DY_PTR + <usize>(d << 2));
        if (!inPalace(nx, ny, side)) continue;
        const nsq = makeSq(nx, ny);
        const target = getSq(nsq);
        if (target != EMPTY && pieceSide(target) == side) continue;
        if (capturesOnly && target == EMPTY) continue;
        store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, target, p));
        count++;
      }
    } else if (pt == PT_ELEPHANT) {
      for (let d: i32 = 0; d < 4; d++) {
        const nx = x + load<i32>(ELEPH_DX_PTR + <usize>(d << 2));
        const ny = y + load<i32>(ELEPH_DY_PTR + <usize>(d << 2));
        if (nx < 0 || nx >= 9 || !inOwnHalf(ny, side) || ny < 0 || ny >= 10) continue;
        const ex = x + load<i32>(ELEPH_EX_PTR + <usize>(d << 2));
        const ey = y + load<i32>(ELEPH_EY_PTR + <usize>(d << 2));
        if (getSq(makeSq(ex, ey)) != EMPTY) continue; // elephant-eye blocked
        const nsq = makeSq(nx, ny);
        const target = getSq(nsq);
        if (target != EMPTY && pieceSide(target) == side) continue;
        if (capturesOnly && target == EMPTY) continue;
        store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, target, p));
        count++;
      }
    } else if (pt == PT_HORSE) {
      for (let d: i32 = 0; d < 8; d++) {
        const nx = x + load<i32>(HORSE_DX_PTR + <usize>(d << 2));
        const ny = y + load<i32>(HORSE_DY_PTR + <usize>(d << 2));
        if (nx < 0 || nx >= 9 || ny < 0 || ny >= 10) continue;
        const lx = x + load<i32>(HORSE_LX_PTR + <usize>(d << 2));
        const ly = y + load<i32>(HORSE_LY_PTR + <usize>(d << 2));
        if (getSq(makeSq(lx, ly)) != EMPTY) continue; // horse-leg blocked
        const nsq = makeSq(nx, ny);
        const target = getSq(nsq);
        if (target != EMPTY && pieceSide(target) == side) continue;
        if (capturesOnly && target == EMPTY) continue;
        store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, target, p));
        count++;
      }
    } else if (pt == PT_CHARIOT) {
      for (let d: i32 = 0; d < 4; d++) {
        const dx = load<i32>(ORTHO_DX_PTR + <usize>(d << 2));
        const dy = load<i32>(ORTHO_DY_PTR + <usize>(d << 2));
        let cx = x + dx;
        let cy = y + dy;
        while (cx >= 0 && cx < 9 && cy >= 0 && cy < 10) {
          const nsq = makeSq(cx, cy);
          const target = getSq(nsq);
          if (target == EMPTY) {
            if (!capturesOnly) {
              store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, EMPTY, p));
              count++;
            }
          } else {
            if (pieceSide(target) != side) {
              store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, target, p));
              count++;
            }
            break;
          }
          cx += dx;
          cy += dy;
        }
      }
    } else if (pt == PT_CANNON) {
      for (let d: i32 = 0; d < 4; d++) {
        const dx = load<i32>(ORTHO_DX_PTR + <usize>(d << 2));
        const dy = load<i32>(ORTHO_DY_PTR + <usize>(d << 2));
        let cx = x + dx;
        let cy = y + dy;
        let jumped = false;
        while (cx >= 0 && cx < 9 && cy >= 0 && cy < 10) {
          const nsq = makeSq(cx, cy);
          const target = getSq(nsq);
          if (!jumped) {
            if (target == EMPTY) {
              if (!capturesOnly) {
                store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, EMPTY, p));
                count++;
              }
            } else {
              jumped = true;
            }
          } else {
            if (target != EMPTY) {
              if (pieceSide(target) != side) {
                store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, target, p));
                count++;
              }
              break;
            }
          }
          cx += dx;
          cy += dy;
        }
      }
    } else if (pt == PT_SOLDIER) {
      const fy = side == SIDE_RED ? y - 1 : y + 1;
      if (fy >= 0 && fy < 10) {
        const nsq = makeSq(x, fy);
        const target = getSq(nsq);
        if ((target == EMPTY && !capturesOnly) || (target != EMPTY && pieceSide(target) != side)) {
          store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, target, p));
          count++;
        }
      }
      if (!inOwnHalf(y, side)) {
        if (x - 1 >= 0) {
          const nsq = makeSq(x - 1, y);
          const target = getSq(nsq);
          if ((target == EMPTY && !capturesOnly) || (target != EMPTY && pieceSide(target) != side)) {
            store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, target, p));
            count++;
          }
        }
        if (x + 1 < 9) {
          const nsq = makeSq(x + 1, y);
          const target = getSq(nsq);
          if ((target == EMPTY && !capturesOnly) || (target != EMPTY && pieceSide(target) != side)) {
            store<u32>(base + <usize>(count << 2), encodeMove(sq, nsq, target, p));
            count++;
          }
        }
      }
    }
  }
  return count;
}

@inline
export function getPlyMove(ply: i32, idx: i32): u32 {
  return load<u32>(MOVE_LIST_PTR + <usize>((ply * MAX_MOVES + idx) << 2));
}

export function perft(depth: i32, ply: i32): u64 {
  if (depth == 0) return 1;
  const count = generatePseudoMoves(ply, false);
  let nodes: u64 = 0;
  const us = sideToMove;
  for (let i: i32 = 0; i < count; i++) {
    const m = getPlyMove(ply, i);
    makeMove(m);
    if (!isKingFacing() && !isInCheck(us)) {
      nodes += perft(depth - 1, ply + 1);
    }
    unmakeMove(m);
  }
  return nodes;
}

export function scoreAndSortMoves(
  ply: i32,
  count: i32,
  ttMove: u32,
  killer1: u32,
  killer2: u32,
  historyPtr: usize
): void {
  const mBase = MOVE_LIST_PTR + <usize>(ply * MAX_MOVES * 4);
  const sBase = SCORE_LIST_PTR + <usize>(ply * MAX_MOVES * 4);

  for (let i: i32 = 0; i < count; i++) {
    const m = load<u32>(mBase + <usize>(i << 2));
    let s: i32 = 0;
    if (m == ttMove) {
      s = 10000000;
    } else {
      const cap = moveCap(m);
      if (cap != EMPTY) {
        const vic = load<i32>(MVV_VALS_PTR + <usize>(pieceType(cap) << 2));
        const att = load<i32>(MVV_VALS_PTR + <usize>(pieceType(movePiece(m)) << 2));
        s = 1000000 + vic * 16 - att;
      } else if (m == killer1) {
        s = 900000;
      } else if (m == killer2) {
        s = 800000;
      } else {
        const p = movePiece(m);
        const to = moveTo(m);
        s = load<i32>(historyPtr + <usize>((p * 90 + to) << 2));
      }
    }
    store<i32>(sBase + <usize>(i << 2), s);
  }
}

export function pickNextMove(ply: i32, startIdx: i32, count: i32): u32 {
  const mBase = MOVE_LIST_PTR + <usize>(ply * MAX_MOVES * 4);
  const sBase = SCORE_LIST_PTR + <usize>(ply * MAX_MOVES * 4);
  let bestIdx = startIdx;
  let bestScore = load<i32>(sBase + <usize>(startIdx << 2));
  for (let i: i32 = startIdx + 1; i < count; i++) {
    const sc = load<i32>(sBase + <usize>(i << 2));
    if (sc > bestScore) {
      bestScore = sc;
      bestIdx = i;
    }
  }
  if (bestIdx != startIdx) {
    const tmpM = load<u32>(mBase + <usize>(startIdx << 2));
    const tmpS = load<i32>(sBase + <usize>(startIdx << 2));
    store<u32>(mBase + <usize>(startIdx << 2), load<u32>(mBase + <usize>(bestIdx << 2)));
    store<i32>(sBase + <usize>(startIdx << 2), bestScore);
    store<u32>(mBase + <usize>(bestIdx << 2), tmpM);
    store<i32>(sBase + <usize>(bestIdx << 2), tmpS);
  }
  return load<u32>(mBase + <usize>(startIdx << 2));
}
