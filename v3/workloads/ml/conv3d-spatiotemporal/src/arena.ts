// Static 16-byte-aligned bump arena for zero-import idempotent 5D tensor storage.

const ARENA_BYTES: usize = 2 * 1024 * 1024;
const ARENA_BASE: usize = memory.data(2 * 1024 * 1024);
let arenaOffset: usize = 0;

export function arenaReset(): void {
  arenaOffset = 0;
}

export function arenaAllocF32(count: i32): usize {
  // Align to 16 bytes for v128 loads/stores
  const aligned = (arenaOffset + 15) & ~(<usize>15);
  const byteLen = <usize>count << 2;
  if (aligned + byteLen > ARENA_BYTES) {
    unreachable();
  }
  const ptr = ARENA_BASE + aligned;
  memory.fill(ptr, 0, byteLen);
  arenaOffset = aligned + byteLen;
  return ptr;
}

export function arenaSave(): usize {
  return arenaOffset;
}

export function arenaRestore(mark: usize): void {
  arenaOffset = mark;
}

export class Rng {
  private s: u64;
  constructor(seed: u64) {
    this.s = seed;
  }
  nextU64(): u64 {
    let x = this.s;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    this.s = x;
    return x * 0x2545F4914F6CDD1D;
  }
  nextDyadicF32(scale: f32): f32 {
    const q = <i32>((this.nextU64() >> 40) % 17) - 8;
    return <f32>q * scale;
  }
}
