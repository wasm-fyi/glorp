import "./abort";
import { arenaCalloc, arenaReset, arenaUsed } from "./arena";
import { buildZendCorpus } from "./programs";
import { executeOpArray, gExecutedOps, vmResetCounters } from "./vm";
import {
  gCowSeparations,
  gPackedToHashPromotions,
  gRehashes,
  zendArrayResetCounters,
} from "./zend_array";
import { ZVAL_SIZE, zvalGetLong } from "./zval";

function fnv64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;
  let totalOps: u64 = 0;
  let totalCows: u64 = 0;
  let totalPromo: u64 = 0;
  let totalRehash: u64 = 0;

  for (let round: i64 = 0; round < 12; round++) {
    arenaReset();
    vmResetCounters();
    zendArrayResetCounters();

    const table = buildZendCorpus(round * 23 + 11);
    const ret0 = arenaCalloc(ZVAL_SIZE);
    executeOpArray(table, 0, new Array<usize>(), ret0, 0);
    h = fnv64(h, <u64>zvalGetLong(ret0));

    const ret1 = arenaCalloc(ZVAL_SIZE);
    executeOpArray(table, 2, new Array<usize>(), ret1, 0);
    h = fnv64(h, <u64>zvalGetLong(ret1));

    h = fnv64(h, <u64>arenaUsed());
    totalOps += gExecutedOps;
    totalCows += gCowSeparations;
    totalPromo += gPackedToHashPromotions;
    totalRehash += gRehashes;
  }

  h = fnv64(h, totalOps);
  h = fnv64(h, totalCows);
  h = fnv64(h, totalPromo);
  h = fnv64(h, totalRehash);
  return h;
}
