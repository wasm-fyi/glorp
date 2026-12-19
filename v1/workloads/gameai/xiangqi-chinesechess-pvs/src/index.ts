import { MOVE_NONE, fnv1aMixU64 } from "./types";
import { initBoardTables, parseFen } from "./board";
import {
  clearSearchTables, searchPosition,
  searchNodes, searchQNodes, searchTTHits, searchRepAdjudications,
  lastBestMove, lastBestScore
} from "./search";
import { NUM_POSITIONS, getPositionFen, getPositionDepth, verifyRulesAndPerft } from "./positions";

export function benchmark(): u64 {
  initBoardTables();
  clearSearchTables();

  const checkVal = verifyRulesAndPerft();
  if (checkVal == 0) {
    return 0xDEAD0001;
  }

  let checksum: u64 = 14695981039346656037;
  checksum = fnv1aMixU64(checksum, checkVal);

  let totalNodes: u64 = 0;
  let totalQNodes: u64 = 0;

  for (let i: i32 = 0; i < NUM_POSITIONS; i++) {
    clearSearchTables();
    const fen = getPositionFen(i);
    if (!parseFen(fen)) {
      return 0xDEAD0002 + <u64>i;
    }
    const depth = getPositionDepth(i);
    const bestMove = searchPosition(depth);
    if (bestMove == MOVE_NONE || searchNodes == 0) {
      return 0xDEAD0010 + <u64>i;
    }

    totalNodes += searchNodes;
    totalQNodes += searchQNodes;

    checksum = fnv1aMixU64(checksum, <u64>lastBestMove);
    checksum = fnv1aMixU64(checksum, <u64><i64>lastBestScore);
    checksum = fnv1aMixU64(checksum, searchNodes);
    checksum = fnv1aMixU64(checksum, searchQNodes);
    checksum = fnv1aMixU64(checksum, searchTTHits);
    checksum = fnv1aMixU64(checksum, searchRepAdjudications);
  }

  checksum = fnv1aMixU64(checksum, totalNodes);
  checksum = fnv1aMixU64(checksum, totalQNodes);
  return checksum;
}
