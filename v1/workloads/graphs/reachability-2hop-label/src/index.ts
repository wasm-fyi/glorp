import {
  allocU64,
  arenaReset,
  FNV_OFFSET,
  fnv1aU64,
  splitmix64,
} from "./arena";
import { buildDag, dagM, dagN, exactReachable } from "./dag";
import { buildGrailIndex, grailMayReach } from "./grail";
import { buildTwoHopIndex, thTotalLabels, twoHopQuery } from "./twohop";

export function benchmark(): u64 {
  let digest: u64 = FNV_OFFSET;

  for (let c: i32 = 0; c < 4; c++) {
    arenaReset();
    let n: i32 = 128;
    let maxDeg: i32 = 3;
    if (c == 1) {
      n = 256;
      maxDeg = 4;
    } else if (c == 2) {
      n = 384;
      maxDeg = 4;
    } else if (c == 3) {
      n = 512;
      maxDeg = 5;
    }

    const seed = (<u64>0x475241494c324801) ^ ((<u64>c) * 0x9e3779b97f4a7c15);
    buildDag(n, maxDeg, seed);
    buildGrailIndex(4, seed ^ 0x123456789abcdef0);
    buildTwoHopIndex();

    const qRng = allocU64(1);
    store<u64>(qRng, seed ^ 0xfeedfacecafebeef);

    let reachCount: u64 = 0;
    let grailPruned: u64 = 0;
    let twoHopHits: u64 = 0;

    const numQueries: i32 = 2000;
    for (let q: i32 = 0; q < numQueries; q++) {
      const u = <i32>(splitmix64(qRng) % (<u64>n));
      const v = <i32>(splitmix64(qRng) % (<u64>n));

      const exact = exactReachable(u, v);
      const may = grailMayReach(u, v);

      if (exact && !may) {
        return (<u64>0xdead8000) | (<u64>c);
      }

      if (!may) {
        grailPruned++;
        if (exact) {
          return (<u64>0xdead8001) | (<u64>c);
        }
      } else {
        const ans2Hop = twoHopQuery(u, v);
        if (ans2Hop != exact) {
          return (<u64>0xdead8002) | (<u64>c);
        }
        if (ans2Hop) twoHopHits++;
      }

      if (twoHopQuery(u, v) != exact) {
        return (<u64>0xdead8003) | (<u64>c);
      }

      if (exact) reachCount++;
    }

    if (grailPruned == 0 || twoHopHits != reachCount) {
      return (<u64>0xdead8004) | (<u64>c);
    }

    digest = fnv1aU64(digest, <u64>dagN);
    digest = fnv1aU64(digest, <u64>dagM);
    digest = fnv1aU64(digest, <u64>thTotalLabels);
    digest = fnv1aU64(digest, reachCount);
    digest = fnv1aU64(digest, grailPruned);
  }

  return digest;
}
