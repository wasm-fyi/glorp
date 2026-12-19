import {
  EMPTY, MOVE_NONE, INF_SCORE, MATE_SCORE, MAX_PLY,
  pieceType, moveCap, movePiece, moveTo
} from "./types";
import {
  boardHash, sideToMove, makeMove, unmakeMove, makeNullMove, unmakeNullMove,
  isKingFacing, isInCheck
} from "./board";
import {
  generatePseudoMoves, getPlyMove, scoreAndSortMoves, pickNextMove
} from "./movegen";
import { evaluate, hasMajorPieces } from "./eval";
import {
  REP_NONE, REP_DRAW, REP_FORBIDDEN_LOSS, REP_FORBIDDEN_WIN,
  pushHistoryRoot, pushHistoryMove, popHistory, adjudicateRepetition
} from "./repetition";

const TT_SIZE: i32 = 8192;
const TT_MASK: u64 = 8191;

const TT_EXACT: u8 = 1;
const TT_LOWER: u8 = 2;
const TT_UPPER: u8 = 3;

// TT layout: 16 bytes per entry: key(u64), bestMove(u32), score(i16), depth(i8), flag(u8)
const TT_PTR: usize = memory.data(8192 * 16);
const KILLERS_PTR: usize = memory.data(34 * 2 * 4);
const HISTORY_PTR: usize = memory.data(15 * 90 * 4);

export let searchNodes: u64 = 0;
export let searchQNodes: u64 = 0;
export let searchTTHits: u64 = 0;
export let searchRepAdjudications: u64 = 0;
export let lastBestMove: u32 = MOVE_NONE;
export let lastBestScore: i32 = 0;

export function clearSearchTables(): void {
  for (let i: i32 = 0; i < TT_SIZE * 2; i++) {
    store<u64>(TT_PTR + <usize>(i << 3), 0);
  }
  for (let i: i32 = 0; i < 34 * 2; i++) {
    store<u32>(KILLERS_PTR + <usize>(i << 2), MOVE_NONE);
  }
  for (let i: i32 = 0; i < 15 * 90; i++) {
    store<i32>(HISTORY_PTR + <usize>(i << 2), 0);
  }
}

function ttStore(key: u64, depth: i32, score: i32, flag: u8, bestMove: u32, ply: i32): void {
  const idx = <i32>(key & TT_MASK);
  const base = TT_PTR + <usize>(idx << 4);
  let s = score;
  if (s > MATE_SCORE - 100) s += ply;
  else if (s < -MATE_SCORE + 100) s -= ply;

  store<u64>(base, key);
  store<u32>(base + 8, bestMove);
  store<i16>(base + 12, <i16>s);
  store<i8>(base + 14, <i8>depth);
  store<u8>(base + 15, flag);
}

function ttProbe(key: u64, depth: i32, alpha: i32, beta: i32, ply: i32): i32 {
  const idx = <i32>(key & TT_MASK);
  const base = TT_PTR + <usize>(idx << 4);
  const storedKey = load<u64>(base);
  if (storedKey != key) return -INF_SCORE - 1;

  const storedDepth = <i32>load<i8>(base + 14);
  if (storedDepth < depth) return -INF_SCORE - 1;

  let s = <i32>load<i16>(base + 12);
  if (s > MATE_SCORE - 100) s -= ply;
  else if (s < -MATE_SCORE + 100) s += ply;

  const flag = load<u8>(base + 15);
  if (flag == TT_EXACT) {
    searchTTHits++;
    return s;
  }
  if (flag == TT_LOWER && s >= beta) {
    searchTTHits++;
    return s;
  }
  if (flag == TT_UPPER && s <= alpha) {
    searchTTHits++;
    return s;
  }
  return -INF_SCORE - 1;
}

function ttBestMove(key: u64): u32 {
  const idx = <i32>(key & TT_MASK);
  const base = TT_PTR + <usize>(idx << 4);
  if (load<u64>(base) == key) {
    return load<u32>(base + 8);
  }
  return MOVE_NONE;
}

function quiescence(alphaIn: i32, beta: i32, ply: i32): i32 {
  searchQNodes++;
  let alpha = alphaIn;
  const standPat = evaluate();
  if (standPat >= beta) return beta;
  if (standPat > alpha) alpha = standPat;
  if (ply >= MAX_PLY - 1) return alpha;

  const count = generatePseudoMoves(ply, true);
  scoreAndSortMoves(ply, count, MOVE_NONE, MOVE_NONE, MOVE_NONE, HISTORY_PTR);

  const us = sideToMove;
  for (let i: i32 = 0; i < count; i++) {
    const m = pickNextMove(ply, i, count);
    makeMove(m);
    if (isKingFacing() || isInCheck(us)) {
      unmakeMove(m);
      continue;
    }
    const score = -quiescence(-beta, -alpha, ply + 1);
    unmakeMove(m);
    if (score >= beta) return beta;
    if (score > alpha) alpha = score;
  }
  return alpha;
}

function pvs(depthIn: i32, alphaIn: i32, beta: i32, ply: i32, allowNull: bool): i32 {
  searchNodes++;

  if (ply > 0) {
    const rep = adjudicateRepetition();
    if (rep != REP_NONE) {
      searchRepAdjudications++;
      if (rep == REP_FORBIDDEN_LOSS) return -MATE_SCORE + ply;
      if (rep == REP_FORBIDDEN_WIN) return MATE_SCORE - ply;
      return 0;
    }
  }

  let alpha = alphaIn;
  const inCheck = isInCheck(sideToMove);
  let depth = depthIn;
  if (inCheck && ply < MAX_PLY - 2) {
    depth += 1;
  }

  if (depth <= 0 || ply >= MAX_PLY - 1) {
    return quiescence(alpha, beta, ply);
  }

  const origAlpha = alpha;
  const key = boardHash;
  const ttVal = ttProbe(key, depth, alpha, beta, ply);
  if (ttVal >= -INF_SCORE) {
    return ttVal;
  }
  const ttMove = ttBestMove(key);

  // Null-move pruning
  if (allowNull && !inCheck && depth >= 3 && ply > 0 && hasMajorPieces(sideToMove)) {
    makeNullMove();
    const nullScore = -pvs(depth - 3, -beta, -beta + 1, ply + 1, false);
    unmakeNullMove();
    if (nullScore >= beta) {
      return beta;
    }
  }

  const count = generatePseudoMoves(ply, false);
  const k1 = load<u32>(KILLERS_PTR + <usize>((ply * 2) << 2));
  const k2 = load<u32>(KILLERS_PTR + <usize>((ply * 2 + 1) << 2));
  scoreAndSortMoves(ply, count, ttMove, k1, k2, HISTORY_PTR);

  let legalMoves: i32 = 0;
  let bestScore = -INF_SCORE;
  let bestMove = MOVE_NONE;
  const us = sideToMove;

  for (let i: i32 = 0; i < count; i++) {
    const m = pickNextMove(ply, i, count);
    makeMove(m);
    if (isKingFacing() || isInCheck(us)) {
      unmakeMove(m);
      continue;
    }
    const gaveCheck = isInCheck(sideToMove);
    pushHistoryMove(m, gaveCheck);

    let score: i32;
    if (legalMoves == 0) {
      score = -pvs(depth - 1, -beta, -alpha, ply + 1, true);
    } else {
      // Late Move Reduction for quiet non-checking late moves
      let r: i32 = 0;
      if (legalMoves >= 4 && depth >= 3 && !inCheck && !gaveCheck && moveCap(m) == EMPTY) {
        r = 1;
      }
      score = -pvs(depth - 1 - r, -alpha - 1, -alpha, ply + 1, true);
      if (score > alpha && (r > 0 || score < beta)) {
        score = -pvs(depth - 1, -beta, -alpha, ply + 1, true);
      }
    }

    popHistory();
    unmakeMove(m);
    legalMoves++;

    if (score > bestScore) {
      bestScore = score;
      bestMove = m;
      if (score > alpha) {
        alpha = score;
        if (alpha >= beta) {
          if (moveCap(m) == EMPTY) {
            if (m != k1) {
              store<u32>(KILLERS_PTR + <usize>((ply * 2 + 1) << 2), k1);
              store<u32>(KILLERS_PTR + <usize>((ply * 2) << 2), m);
            }
            const hp = HISTORY_PTR + <usize>((movePiece(m) * 90 + moveTo(m)) << 2);
            const oldH = load<i32>(hp);
            store<i32>(hp, oldH + depth * depth);
          }
          ttStore(key, depth, beta, TT_LOWER, m, ply);
          return beta;
        }
      }
    }
  }

  if (legalMoves == 0) {
    // In Xiangqi, both checkmate and stalemate are losses!
    return -MATE_SCORE + ply;
  }

  const flag = bestScore <= origAlpha ? TT_UPPER : TT_EXACT;
  ttStore(key, depth, bestScore, flag, bestMove, ply);
  return bestScore;
}

export function searchPosition(maxDepth: i32): u32 {
  searchNodes = 0;
  searchQNodes = 0;
  searchTTHits = 0;
  searchRepAdjudications = 0;
  lastBestMove = MOVE_NONE;
  lastBestScore = 0;

  pushHistoryRoot();

  for (let d: i32 = 1; d <= maxDepth; d++) {
    const score = pvs(d, -INF_SCORE, INF_SCORE, 0, true);
    const bm = ttBestMove(boardHash);
    if (bm != MOVE_NONE) {
      lastBestMove = bm;
      lastBestScore = score;
    }
  }

  return lastBestMove;
}
