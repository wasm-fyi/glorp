import {
  BOARD_SQ, EMPTY, SIDE_RED, SIDE_BLACK,
  PT_KING, PT_ADVISOR, PT_ELEPHANT, PT_HORSE, PT_CHARIOT, PT_CANNON, PT_SOLDIER,
  pieceSide, pieceType, sqX, sqY, makeSq
} from "./types";
import { getSq, sideToMove } from "./board";

const PIECE_VALUES_PTR: usize = memory.data<i32>([0, 10000, 120, 120, 400, 900, 450, 100]);

// Red piece-square tables (y=0..9, where y=0 is Black back rank and y=9 is Red back rank)
// Symmetry across files x=0..8
const FILE_CENTER_BONUS_PTR: usize = memory.data<i32>([0, 4, 8, 12, 16, 12, 8, 4, 0]);

const SOLDIER_ADVANCE_RED_PTR: usize = memory.data<i32>([
   20, 35, 65, 85, 95,
   10,  5,  0,  0,  0
]);

const HORSE_RANK_RED_PTR: usize = memory.data<i32>([
  12, 24, 32, 34, 30, 24, 16, 12, 6, -4
]);

const CANNON_RANK_RED_PTR: usize = memory.data<i32>([
  18, 14, 18, 12, 10, 10, 8, 14, 6, 4
]);

const CHARIOT_RANK_RED_PTR: usize = memory.data<i32>([
  24, 28, 22, 20, 18, 16, 12, 8, 6, 0
]);

export function evaluate(): i32 {
  let score: i32 = 0; // positive = good for Red
  let redAdvisors: i32 = 0;
  let blackAdvisors: i32 = 0;
  let redElephants: i32 = 0;
  let blackElephants: i32 = 0;

  for (let sq: i32 = 0; sq < BOARD_SQ; sq++) {
    const p = getSq(sq);
    if (p == EMPTY) continue;
    const side = pieceSide(p);
    const pt = pieceType(p);
    const x = sqX(sq);
    const y = sqY(sq);
    const ry = side == SIDE_RED ? y : (9 - y);

    let val = load<i32>(PIECE_VALUES_PTR + <usize>(pt << 2));

    if (pt == PT_SOLDIER) {
      val += load<i32>(SOLDIER_ADVANCE_RED_PTR + <usize>(ry << 2));
      if (ry <= 4) {
        val += load<i32>(FILE_CENTER_BONUS_PTR + <usize>(x << 2)) * 2;
      }
    } else if (pt == PT_HORSE) {
      val += load<i32>(HORSE_RANK_RED_PTR + <usize>(ry << 2)) + load<i32>(FILE_CENTER_BONUS_PTR + <usize>(x << 2));
      if (x == 0 || x == 8) val -= 12;
    } else if (pt == PT_CANNON) {
      val += load<i32>(CANNON_RANK_RED_PTR + <usize>(ry << 2));
      if (x == 4) val += 18; // central cannon battery control
      else if (x == 1 || x == 7) val += 6;
    } else if (pt == PT_CHARIOT) {
      val += load<i32>(CHARIOT_RANK_RED_PTR + <usize>(ry << 2)) + (load<i32>(FILE_CENTER_BONUS_PTR + <usize>(x << 2)) >> 1);
      // Open file bonus for chariot
      let blockers: i32 = 0;
      for (let yy: i32 = 0; yy < 10; yy++) {
        if (yy != y && getSq(makeSq(x, yy)) != EMPTY) blockers++;
      }
      if (blockers <= 1) val += 24;
      else if (blockers == 2) val += 10;
    } else if (pt == PT_ADVISOR) {
      if (side == SIDE_RED) redAdvisors++;
      else blackAdvisors++;
      if (x == 4 && (ry == 8)) val += 10;
    } else if (pt == PT_ELEPHANT) {
      if (side == SIDE_RED) redElephants++;
      else blackElephants++;
      if (x == 4 && ry == 7) val += 8;
    } else if (pt == PT_KING) {
      if (ry == 9 && x == 4) val += 10;
    }

    if (side == SIDE_RED) score += val;
    else score -= val;
  }

  // Full-guard synergy bonus (double advisor + double elephant protects against cannon/horse mates)
  if (redAdvisors == 2 && redElephants == 2) score += 30;
  if (blackAdvisors == 2 && blackElephants == 2) score -= 30;

  return sideToMove == SIDE_RED ? score : -score;
}

export function hasMajorPieces(side: i32): bool {
  for (let sq: i32 = 0; sq < BOARD_SQ; sq++) {
    const p = getSq(sq);
    if (p != EMPTY && pieceSide(p) == side) {
      const pt = pieceType(p);
      if (pt == PT_CHARIOT || pt == PT_CANNON || pt == PT_HORSE) return true;
    }
  }
  return false;
}
