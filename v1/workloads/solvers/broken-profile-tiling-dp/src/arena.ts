// Deterministic linear-memory bump arena for pure Wasm 1.0 MVP
// Zero runtime GC, zero bulk-memory ops, 100% resettable across calls.

const PAGE_SIZE: usize = 65536;
const ARENA_PAGES: i32 = 64; // 4 MiB workspace
const ARENA_BYTES: usize = (<usize>ARENA_PAGES) * PAGE_SIZE;

let arenaBase: usize = 0;
let arenaPos: usize = 0;
let arenaEnd: usize = 0;

export function arenaReset(): void {
  if (arenaBase == 0) {
    const oldPages = memory.size();
    const res = memory.grow(ARENA_PAGES);
    if (res < 0) unreachable();
    arenaBase = (<usize>oldPages) * PAGE_SIZE;
    arenaEnd = arenaBase + ARENA_BYTES;
  }
  arenaPos = arenaBase;
}

@inline
export function arenaMark(): usize {
  return arenaPos;
}

@inline
export function arenaRewind(mark: usize): void {
  arenaPos = mark;
}

@inline
function align8(p: usize): usize {
  return (p + 7) & ~(<usize>7);
}

export function arenaAllocBytes(bytes: usize): usize {
  const ptr = align8(arenaPos);
  const next = ptr + bytes;
  if (next > arenaEnd) unreachable();
  arenaPos = next;
  return ptr;
}

@inline
export function arenaAllocU64(count: i32): usize {
  return arenaAllocBytes((<usize>count) << 3);
}

@inline
export function arenaAllocU32(count: i32): usize {
  return arenaAllocBytes((<usize>count) << 2);
}

@inline
export function arenaAllocU8(count: i32): usize {
  return arenaAllocBytes(<usize>count);
}

export function zeroU64(ptr: usize, count: i32): void {
  for (let i = 0; i < count; i++) {
    store<u64>(ptr + ((<usize>i) << 3), 0);
  }
}

export function fillI32(ptr: usize, count: i32, val: i32): void {
  for (let i = 0; i < count; i++) {
    store<i32>(ptr + ((<usize>i) << 2), val);
  }
}
