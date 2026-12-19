// Deterministic linear-memory bump arena for Wasm 1.0 MVP (zero GC, zero imports, 100% resettable)

const PAGE_SIZE: usize = 65536;
const ARENA_PAGES: i32 = 160; // 10 MiB arena
const ARENA_BYTES: usize = (<usize>ARENA_PAGES) * PAGE_SIZE;

let arenaBase: usize = 0;
let arenaPos: usize = 0;
let arenaEnd: usize = 0;

export function arenaInit(): void {
  if (arenaBase == 0) {
    const oldPages = memory.size();
    memory.grow(ARENA_PAGES);
    arenaBase = (<usize>oldPages) * PAGE_SIZE;
    arenaEnd = arenaBase + ARENA_BYTES;
  }
  arenaPos = arenaBase;
}

export function arenaReset(): void {
  if (arenaBase == 0) {
    arenaInit();
  } else {
    arenaPos = arenaBase;
  }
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
export function arenaUsed(): usize {
  return arenaPos - arenaBase;
}

@inline
function align8(p: usize): usize {
  return (p + 7) & ~(<usize>7);
}

export function arenaAllocBytes(bytes: usize): usize {
  const ptr = align8(arenaPos);
  const next = ptr + bytes;
  if (next > arenaEnd) {
    unreachable();
  }
  arenaPos = next;
  return ptr;
}

@inline
export function arenaAllocI32(count: i32): usize {
  return arenaAllocBytes((<usize>count) << 2);
}

@inline
export function arenaAllocF64(count: i32): usize {
  return arenaAllocBytes((<usize>count) << 3);
}

@inline
export function arenaAllocU8(count: i32): usize {
  return arenaAllocBytes(<usize>count);
}

export function zeroI32(ptr: usize, count: i32): void {
  for (let i: i32 = 0; i < count; i++) {
    store<i32>(ptr + ((<usize>i) << 2), 0);
  }
}

export function fillI32(ptr: usize, count: i32, val: i32): void {
  for (let i: i32 = 0; i < count; i++) {
    store<i32>(ptr + ((<usize>i) << 2), val);
  }
}

export function zeroF64(ptr: usize, count: i32): void {
  for (let i: i32 = 0; i < count; i++) {
    store<f64>(ptr + ((<usize>i) << 3), 0.0);
  }
}

export function zeroU8(ptr: usize, count: i32): void {
  for (let i: i32 = 0; i < count; i++) {
    store<u8>(ptr + (<usize>i), 0);
  }
}

export function copyF64(dst: usize, src: usize, count: i32): void {
  for (let i: i32 = 0; i < count; i++) {
    const off = (<usize>i) << 3;
    store<f64>(dst + off, load<f64>(src + off));
  }
}
