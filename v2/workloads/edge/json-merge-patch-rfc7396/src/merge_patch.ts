import {
  NODE_NULL,
  NODE_OBJ,
  allocNode,
  commitScratchEntries,
  compareKeys,
  getEntryKLen,
  getEntryKPtr,
  getEntryVal,
  getScratchTop,
  nodeA,
  nodeB,
  nodeKind,
  pushScratchEntry,
} from "./json";

// RFC 7396 Section 2: MergePatch(Target, Patch)
// Executed directly over key-sorted object trees via O(N + M) sorted two-pointer merge.
export function mergePatch(targetId: i32, patchId: i32): i32 {
  if (nodeKind(patchId) != NODE_OBJ) {
    return patchId;
  }

  let tStart: i32 = 0;
  let tCount: i32 = 0;
  if (targetId >= 0 && nodeKind(targetId) == NODE_OBJ) {
    tStart = nodeA(targetId);
    tCount = nodeB(targetId);
  }

  const pStart = nodeA(patchId);
  const pCount = nodeB(patchId);

  const scratchBase = getScratchTop();
  let ti: i32 = 0;
  let pi: i32 = 0;
  let outCount: i32 = 0;

  while (ti < tCount && pi < pCount) {
    const tkp = getEntryKPtr(tStart + ti);
    const tkl = getEntryKLen(tStart + ti);
    const tval = getEntryVal(tStart + ti);

    const pkp = getEntryKPtr(pStart + pi);
    const pkl = getEntryKLen(pStart + pi);
    const pval = getEntryVal(pStart + pi);

    const cmp = compareKeys(tkp, tkl, pkp, pkl);
    if (cmp < 0) {
      pushScratchEntry(tkp, tkl, tval);
      outCount++;
      ti++;
    } else if (cmp > 0) {
      // Key only in patch: omit if explicit null, else recursively sanitize nested nulls
      if (nodeKind(pval) != NODE_NULL) {
        const merged = mergePatch(-1, pval);
        pushScratchEntry(pkp, pkl, merged);
        outCount++;
      }
      pi++;
    } else {
      // Key in both: explicit null deletes key; otherwise recursive merge
      if (nodeKind(pval) != NODE_NULL) {
        const merged = mergePatch(tval, pval);
        pushScratchEntry(pkp, pkl, merged);
        outCount++;
      }
      ti++;
      pi++;
    }
  }

  while (ti < tCount) {
    pushScratchEntry(
      getEntryKPtr(tStart + ti),
      getEntryKLen(tStart + ti),
      getEntryVal(tStart + ti)
    );
    outCount++;
    ti++;
  }

  while (pi < pCount) {
    const pkp = getEntryKPtr(pStart + pi);
    const pkl = getEntryKLen(pStart + pi);
    const pval = getEntryVal(pStart + pi);
    if (nodeKind(pval) != NODE_NULL) {
      const merged = mergePatch(-1, pval);
      pushScratchEntry(pkp, pkl, merged);
      outCount++;
    }
    pi++;
  }

  const entryStart = commitScratchEntries(scratchBase, outCount);
  return allocNode(NODE_OBJ, entryStart, outCount);
}
