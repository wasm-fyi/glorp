import "./abort";
import { BlastStore, MAX_HSPS, mix64, synthesizeOutfmt6Stream } from "./blast_types";
import { aggregateAndFilterHsps, extractRbhChecksum } from "./hsp_merger";

const globalStore = new BlastStore();
const globalOrder = new StaticArray<i32>(MAX_HSPS);

export function benchmark(): u64 {
  globalStore.reset();
  synthesizeOutfmt6Stream(globalStore);
  aggregateAndFilterHsps(globalStore, globalOrder);

  let h: u64 = 14695981039346656037;
  h = mix64(h, u64(globalStore.hspCount));
  h = mix64(h, u64(globalStore.pairCount));

  for (let p = 0; p < globalStore.pairCount; p++) {
    h = mix64(h, u64(globalStore.pairDir[p]));
    h = mix64(h, u64(globalStore.pairQ[p]));
    h = mix64(h, u64(globalStore.pairS[p]));
    h = mix64(h, u64(i64(globalStore.pairAdjScore[p] * 1000.0)));
    h = mix64(h, u64(i64(globalStore.pairQcov[p] * 10000.0)));
    h = mix64(h, u64(i64(globalStore.pairPident[p] * 100.0)));
    h = mix64(h, u64(globalStore.pairElog10Q[p]));
  }

  return extractRbhChecksum(globalStore, h);
}
