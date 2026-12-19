import { MAX_HEAP } from "./types";

// Shared Best-Bin-First Min-Heap across all 4 randomized KD-Trees
const HEAP_DIST = memory.data(MAX_HEAP * 4);
const HEAP_TREE = memory.data(MAX_HEAP * 4);
const HEAP_NODE = memory.data(MAX_HEAP * 4);

export let heapSize: i32 = 0;

export function heapReset(): void {
  heapSize = 0;
}

export function heapPush(dist: i32, treeId: i32, nodeId: i32): void {
  if (heapSize >= MAX_HEAP) return;
  let i = heapSize++;
  while (i > 0) {
    const parent = (i - 1) >> 1;
    const pDist = load<i32>(HEAP_DIST + <usize>parent * 4);
    if (pDist <= dist) break;
    store<i32>(HEAP_DIST + <usize>i * 4, pDist);
    store<i32>(HEAP_TREE + <usize>i * 4, load<i32>(HEAP_TREE + <usize>parent * 4));
    store<i32>(HEAP_NODE + <usize>i * 4, load<i32>(HEAP_NODE + <usize>parent * 4));
    i = parent;
  }
  store<i32>(HEAP_DIST + <usize>i * 4, dist);
  store<i32>(HEAP_TREE + <usize>i * 4, treeId);
  store<i32>(HEAP_NODE + <usize>i * 4, nodeId);
}

export let poppedDist: i32 = 0;
export let poppedTree: i32 = 0;
export let poppedNode: i32 = 0;

export function heapPop(): boolean {
  if (heapSize <= 0) return false;
  poppedDist = load<i32>(HEAP_DIST);
  poppedTree = load<i32>(HEAP_TREE);
  poppedNode = load<i32>(HEAP_NODE);

  heapSize--;
  if (heapSize > 0) {
    const lastD = load<i32>(HEAP_DIST + <usize>heapSize * 4);
    const lastT = load<i32>(HEAP_TREE + <usize>heapSize * 4);
    const lastN = load<i32>(HEAP_NODE + <usize>heapSize * 4);
    let i: i32 = 0;
    while (true) {
      const left = (i << 1) + 1;
      if (left >= heapSize) break;
      const right = left + 1;
      let smallest = left;
      if (
        right < heapSize &&
        load<i32>(HEAP_DIST + <usize>right * 4) <
          load<i32>(HEAP_DIST + <usize>left * 4)
      ) {
        smallest = right;
      }
      const sDist = load<i32>(HEAP_DIST + <usize>smallest * 4);
      if (lastD <= sDist) break;
      store<i32>(HEAP_DIST + <usize>i * 4, sDist);
      store<i32>(HEAP_TREE + <usize>i * 4, load<i32>(HEAP_TREE + <usize>smallest * 4));
      store<i32>(HEAP_NODE + <usize>i * 4, load<i32>(HEAP_NODE + <usize>smallest * 4));
      i = smallest;
    }
    store<i32>(HEAP_DIST + <usize>i * 4, lastD);
    store<i32>(HEAP_TREE + <usize>i * 4, lastT);
    store<i32>(HEAP_NODE + <usize>i * 4, lastN);
  }
  return true;
}
