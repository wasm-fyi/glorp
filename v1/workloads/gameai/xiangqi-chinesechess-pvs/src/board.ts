import {
  BOARD_SQ, EMPTY, SIDE_RED, SIDE_BLACK,
  R_KING, R_ADVISOR, R_ELEPHANT, R_HORSE, R_CHARIOT, R_CANNON, R_SOLDIER,
  B_KING, B_ADVISOR, B_ELEPHANT, B_HORSE, B_CHARIOT, B_CANNON, B_SOLDIER,
  PT_CHARIOT, PT_CANNON, PT_HORSE, PT_SOLDIER,
  pieceSide, pieceType, makePiece, sqX, sqY, makeSq,
  moveFrom, moveTo, moveCap, movePiece
} from "./types";

// Static board and Zobrist buffers (zero heap allocation, 100% idempotent)
export const BOARD_PTR: usize = memory.data(90 * 4);
export const ZOBRIST_PTR: usize = memory.data(15 * 90 * 8); // 15 pieces * 90 squares * u64
export const ZOBRIST_SIDE_PTR: usize = memory.data(8);

export const ORTHO_DX_PTR: usize = memory.data<i32>([1, -1, 0, 0]);
export const ORTHO_DY_PTR: usize = memory.data<i32>([0, 0, 1, -1]);
export const DIAG_DX_PTR: usize = memory.data<i32>([-1, 1, -1, 1]);
export const DIAG_DY_PTR: usize = memory.data<i32>([-1, -1, 1, 1]);

// Horse 8 offsets: (dx, dy) and corresponding leg offsets (lx, ly)
export const HORSE_DX_PTR: usize = memory.data<i32>([1, 2, 2, 1, -1, -2, -2, -1]);
export const HORSE_DY_PTR: usize = memory.data<i32>([-2, -1, 1, 2, 2, 1, -1, -2]);
export const HORSE_LX_PTR: usize = memory.data<i32>([0, 1, 1, 0, 0, -1, -1, 0]);
export const HORSE_LY_PTR: usize = memory.data<i32>([-1, 0, 0, 1, 1, 0, 0, -1]);

// Elephant 4 offsets: (dx, dy) and eye offsets (ex, ey)
export const ELEPH_DX_PTR: usize = memory.data<i32>([-2, 2, -2, 2]);
export const ELEPH_DY_PTR: usize = memory.data<i32>([-2, -2, 2, 2]);
export const ELEPH_EX_PTR: usize = memory.data<i32>([-1, 1, -1, 1]);
export const ELEPH_EY_PTR: usize = memory.data<i32>([-1, -1, 1, 1]);

// Palace check bitmask over 90 squares (split into low 45 / high 45 in two u64s)
export let sideToMove: i32 = SIDE_RED;
export let redKingSq: i32 = -1;
export let blackKingSq: i32 = -1;
export let boardHash: u64 = 0;

function splitmix64(state: u64): u64 {
  let z = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

export function initBoardTables(): void {
  let seed: u64 = 0x5849414E47514931;
  for (let p: i32 = 0; p < 15; p++) {
    for (let sq: i32 = 0; sq < BOARD_SQ; sq++) {
      seed += 0x9e3779b97f4a7c15;
      const key = p == 0 ? <u64>0 : splitmix64(seed);
      store<u64>(ZOBRIST_PTR + <usize>((p * 90 + sq) << 3), key);
    }
  }
  seed += 0x9e3779b97f4a7c15;
  store<u64>(ZOBRIST_SIDE_PTR, splitmix64(seed));
}

@inline
export function getSq(sq: i32): i32 {
  return load<i32>(BOARD_PTR + <usize>(sq << 2));
}

@inline
export function setSq(sq: i32, p: i32): void {
  store<i32>(BOARD_PTR + <usize>(sq << 2), p);
}

@inline
export function zobristAt(p: i32, sq: i32): u64 {
  return load<u64>(ZOBRIST_PTR + <usize>((p * 90 + sq) << 3));
}

export function recomputeBoardState(): void {
  let h: u64 = 0;
  redKingSq = -1;
  blackKingSq = -1;
  for (let sq: i32 = 0; sq < BOARD_SQ; sq++) {
    const p = getSq(sq);
    if (p != EMPTY) {
      h ^= zobristAt(p, sq);
      if (p == R_KING) redKingSq = sq;
      else if (p == B_KING) blackKingSq = sq;
    }
  }
  if (sideToMove == SIDE_BLACK) {
    h ^= load<u64>(ZOBRIST_SIDE_PTR);
  }
  boardHash = h;
}

function charToPiece(c: i32): i32 {
  if (c == 75) return R_KING;     // 'K'
  if (c == 65) return R_ADVISOR;  // 'A'
  if (c == 66) return R_ELEPHANT; // 'B'
  if (c == 69) return R_ELEPHANT; // 'E'
  if (c == 78) return R_HORSE;    // 'N'
  if (c == 72) return R_HORSE;    // 'H'
  if (c == 82) return R_CHARIOT;  // 'R'
  if (c == 67) return R_CANNON;   // 'C'
  if (c == 80) return R_SOLDIER;  // 'P'
  if (c == 107) return B_KING;    // 'k'
  if (c == 97) return B_ADVISOR;  // 'a'
  if (c == 98) return B_ELEPHANT; // 'b'
  if (c == 101) return B_ELEPHANT;// 'e'
  if (c == 110) return B_HORSE;   // 'n'
  if (c == 104) return B_HORSE;   // 'h'
  if (c == 114) return B_CHARIOT; // 'r'
  if (c == 99) return B_CANNON;   // 'c'
  if (c == 112) return B_SOLDIER; // 'p'
  return EMPTY;
}

export function parseFen(fen: string): bool {
  for (let i: i32 = 0; i < BOARD_SQ; i++) {
    setSq(i, EMPTY);
  }
  let sq: i32 = 0;
  let i: i32 = 0;
  const n = fen.length;
  while (i < n && sq < BOARD_SQ) {
    const c = fen.charCodeAt(i);
    if (c == 32) break; // ' '
    if (c == 47) {      // '/'
      i++;
      continue;
    }
    if (c >= 49 && c <= 57) { // '1'..'9'
      sq += c - 48;
    } else {
      const p = charToPiece(c);
      if (p == EMPTY) return false;
      setSq(sq, p);
      sq++;
    }
    i++;
  }
  if (sq != BOARD_SQ) return false;
  while (i < n && fen.charCodeAt(i) == 32) i++;
  if (i < n && (fen.charCodeAt(i) == 98 || fen.charCodeAt(i) == 66)) { // 'b' or 'B'
    sideToMove = SIDE_BLACK;
  } else {
    sideToMove = SIDE_RED;
  }
  recomputeBoardState();
  return redKingSq >= 0 && blackKingSq >= 0;
}

export function makeMove(m: u32): void {
  const from = moveFrom(m);
  const to = moveTo(m);
  const cap = moveCap(m);
  const piece = movePiece(m);

  boardHash ^= zobristAt(piece, from);
  if (cap != EMPTY) {
    boardHash ^= zobristAt(cap, to);
    if (cap == R_KING) redKingSq = -1;
    else if (cap == B_KING) blackKingSq = -1;
  }
  boardHash ^= zobristAt(piece, to);
  boardHash ^= load<u64>(ZOBRIST_SIDE_PTR);

  setSq(from, EMPTY);
  setSq(to, piece);
  if (piece == R_KING) redKingSq = to;
  else if (piece == B_KING) blackKingSq = to;

  sideToMove ^= 1;
}

export function unmakeMove(m: u32): void {
  const from = moveFrom(m);
  const to = moveTo(m);
  const cap = moveCap(m);
  const piece = movePiece(m);

  sideToMove ^= 1;
  boardHash ^= load<u64>(ZOBRIST_SIDE_PTR);
  boardHash ^= zobristAt(piece, to);
  if (cap != EMPTY) {
    boardHash ^= zobristAt(cap, to);
    if (cap == R_KING) redKingSq = to;
    else if (cap == B_KING) blackKingSq = to;
  }
  boardHash ^= zobristAt(piece, from);

  setSq(from, piece);
  setSq(to, cap);
  if (piece == R_KING) redKingSq = from;
  else if (piece == B_KING) blackKingSq = from;
}

export function makeNullMove(): void {
  boardHash ^= load<u64>(ZOBRIST_SIDE_PTR);
  sideToMove ^= 1;
}

export function unmakeNullMove(): void {
  sideToMove ^= 1;
  boardHash ^= load<u64>(ZOBRIST_SIDE_PTR);
}

// Flying General check: true if both kings are on same file with zero pieces between them.
export function isKingFacing(): bool {
  if (redKingSq < 0 || blackKingSq < 0) return false;
  const rx = sqX(redKingSq);
  const bx = sqX(blackKingSq);
  if (rx != bx) return false;
  const by = sqY(blackKingSq);
  const ry = sqY(redKingSq);
  for (let y: i32 = by + 1; y < ry; y++) {
    if (getSq(makeSq(rx, y)) != EMPTY) return false;
  }
  return true;
}

// True if `sq` is attacked by `attackerSide` (also checks flying general if sq is a king).
export function isSquareAttackedBy(sq: i32, attackerSide: i32): bool {
  const x = sqX(sq);
  const y = sqY(sq);
  const oppChariot = makePiece(attackerSide, PT_CHARIOT);
  const oppCannon = makePiece(attackerSide, PT_CANNON);
  const oppHorse = makePiece(attackerSide, PT_HORSE);
  const oppSoldier = makePiece(attackerSide, PT_SOLDIER);
  const oppKing = makePiece(attackerSide, 1);

  // 1. Orthogonal rays: Chariot, King (flying general), and Cannon (1 screen)
  for (let d: i32 = 0; d < 4; d++) {
    const dx = load<i32>(ORTHO_DX_PTR + <usize>(d << 2));
    const dy = load<i32>(ORTHO_DY_PTR + <usize>(d << 2));
    let cx = x + dx;
    let cy = y + dy;
    let screens: i32 = 0;
    while (cx >= 0 && cx < 9 && cy >= 0 && cy < 10) {
      const p = getSq(makeSq(cx, cy));
      if (p != EMPTY) {
        if (screens == 0) {
          if (p == oppChariot || p == oppKing) return true;
          screens = 1;
        } else {
          if (p == oppCannon) return true;
          break;
        }
      }
      cx += dx;
      cy += dy;
    }
  }

  // 2. Horse attacks (reverse check: horse at (x - hdx, y - hdy) has leg at (x - hdx + hlx, y - hdy + hly))
  for (let i: i32 = 0; i < 8; i++) {
    const hx = x - load<i32>(HORSE_DX_PTR + <usize>(i << 2));
    const hy = y - load<i32>(HORSE_DY_PTR + <usize>(i << 2));
    if (hx >= 0 && hx < 9 && hy >= 0 && hy < 10) {
      if (getSq(makeSq(hx, hy)) == oppHorse) {
        const lx = hx + load<i32>(HORSE_LX_PTR + <usize>(i << 2));
        const ly = hy + load<i32>(HORSE_LY_PTR + <usize>(i << 2));
        if (getSq(makeSq(lx, ly)) == EMPTY) return true;
      }
    }
  }

  // 3. Soldier attacks (forward from attacker's perspective, or sideways if attacker crossed river)
  if (attackerSide == SIDE_RED) {
    // Red soldiers move -y (so attacker below at y+1 attacks sq)
    if (y + 1 < 10 && getSq(makeSq(x, y + 1)) == oppSoldier) return true;
    if (y <= 4) {
      if (x - 1 >= 0 && getSq(makeSq(x - 1, y)) == oppSoldier) return true;
      if (x + 1 < 9 && getSq(makeSq(x + 1, y)) == oppSoldier) return true;
    }
  } else {
    // Black soldiers move +y (so attacker above at y-1 attacks sq)
    if (y - 1 >= 0 && getSq(makeSq(x, y - 1)) == oppSoldier) return true;
    if (y >= 5) {
      if (x - 1 >= 0 && getSq(makeSq(x - 1, y)) == oppSoldier) return true;
      if (x + 1 < 9 && getSq(makeSq(x + 1, y)) == oppSoldier) return true;
    }
  }

  return false;
}

export function isInCheck(side: i32): bool {
  const ksq = side == SIDE_RED ? redKingSq : blackKingSq;
  if (ksq < 0) return true;
  return isSquareAttackedBy(ksq, side ^ 1);
}
