// Resettable bump arena backed by static linear memory so repeated benchmark() calls are 100% idempotent.
const ARENA_SIZE: usize = 524288; // 512 KiB
const ARENA_BASE: usize = memory.data(524288);
let arenaOffset: usize = 0;

export function arenaReset(): void {
  arenaOffset = 0;
}

export function arenaUsed(): usize {
  return arenaOffset;
}

export function arenaAlloc(bytes: usize): usize {
  const aligned: usize = (arenaOffset + 7) & ~<usize>7;
  if (aligned + bytes > ARENA_SIZE) {
    unreachable();
  }
  arenaOffset = aligned + bytes;
  return ARENA_BASE + aligned;
}

export function arenaCalloc(bytes: usize): usize {
  const ptr = arenaAlloc(bytes);
  memory.fill(ptr, 0, bytes);
  return ptr;
}

export function arenaCopy(dst: usize, src: usize, bytes: usize): void {
  memory.copy(dst, src, bytes);
}
