export const BOARD_W: i32 = 9;
export const BOARD_H: i32 = 10;
export const BOARD_SQ: i32 = 90;

export const SIDE_RED: i32 = 0;
export const SIDE_BLACK: i32 = 1;

export const EMPTY: i32 = 0;
export const R_KING: i32 = 1;
export const R_ADVISOR: i32 = 2;
export const R_ELEPHANT: i32 = 3;
export const R_HORSE: i32 = 4;
export const R_CHARIOT: i32 = 5;
export const R_CANNON: i32 = 6;
export const R_SOLDIER: i32 = 7;

export const B_KING: i32 = 8;
export const B_ADVISOR: i32 = 9;
export const B_ELEPHANT: i32 = 10;
export const B_HORSE: i32 = 11;
export const B_CHARIOT: i32 = 12;
export const B_CANNON: i32 = 13;
export const B_SOLDIER: i32 = 14;

export const PT_NONE: i32 = 0;
export const PT_KING: i32 = 1;
export const PT_ADVISOR: i32 = 2;
export const PT_ELEPHANT: i32 = 3;
export const PT_HORSE: i32 = 4;
export const PT_CHARIOT: i32 = 5;
export const PT_CANNON: i32 = 6;
export const PT_SOLDIER: i32 = 7;

export const MOVE_NONE: u32 = 0;
export const INF_SCORE: i32 = 30000;
export const MATE_SCORE: i32 = 29000;
export const MAX_PLY: i32 = 32;
export const MAX_MOVES: i32 = 128;

// Move packing: from(7) | to(7)<<7 | cap(4)<<14 | piece(4)<<18
@inline
export function encodeMove(from: i32, to: i32, cap: i32, piece: i32): u32 {
  return <u32>(from | (to << 7) | (cap << 14) | (piece << 18));
}

@inline
export function moveFrom(m: u32): i32 {
  return <i32>(m & 0x7F);
}

@inline
export function moveTo(m: u32): i32 {
  return <i32>((m >> 7) & 0x7F);
}

@inline
export function moveCap(m: u32): i32 {
  return <i32>((m >> 14) & 0xF);
}

@inline
export function movePiece(m: u32): i32 {
  return <i32>((m >> 18) & 0xF);
}

@inline
export function pieceSide(p: i32): i32 {
  if (p == 0) return -1;
  return p <= 7 ? SIDE_RED : SIDE_BLACK;
}

@inline
export function pieceType(p: i32): i32 {
  if (p == 0) return 0;
  return p <= 7 ? p : p - 7;
}

@inline
export function makePiece(side: i32, pt: i32): i32 {
  return side == SIDE_RED ? pt : pt + 7;
}

@inline
export function sqX(sq: i32): i32 {
  return sq % 9;
}

@inline
export function sqY(sq: i32): i32 {
  return sq / 9;
}

@inline
export function makeSq(x: i32, y: i32): i32 {
  return y * 9 + x;
}

@inline
export function fnv1aMixU64(h: u64, v: u64): u64 {
  let acc = h;
  for (let s: u32 = 0; s < 64; s += 8) {
    acc ^= (v >> s) & 0xFF;
    acc *= 1099511628211;
  }
  return acc;
}
