// Static bump arena in AssemblyScript linear memory (reset per benchmark() call for 100% idempotence).

const ARENA_BYTES: usize = 262144; // 256 KiB static staging arena
const ARENA_PTR: usize = memory.data(262144);

let arenaOffset: usize = 0;

export function resetArena(): void {
  arenaOffset = 0;
  memory.fill(ARENA_PTR, 0, 4096);
}

@inline
export function arenaBase(): usize {
  return ARENA_PTR;
}

export function allocBytes(bytes: usize): usize {
  const aligned = (bytes + 7) & ~(<usize>7);
  if (arenaOffset + aligned > ARENA_BYTES) {
    unreachable();
  }
  const ptr = ARENA_PTR + arenaOffset;
  arenaOffset += aligned;
  return ptr;
}

export function allocI32Array(len: i32): usize {
  return allocBytes(<usize>len * 4);
}
