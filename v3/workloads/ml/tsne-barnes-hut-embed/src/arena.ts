// Static 16-byte-aligned bump arena for zero-import idempotent t-SNE storage.

const ARENA_BYTES: usize = 4 * 1024 * 1024;
const ARENA_BASE: usize = memory.data(4 * 1024 * 1024);
let arenaOffset: usize = 0;

export function arenaReset(): void {
  arenaOffset = 0;
}

export function arenaAllocBytes(byteLen: usize): usize {
  const aligned = (arenaOffset + 15) & ~(<usize>15);
  if (aligned + byteLen > ARENA_BYTES) {
    unreachable();
  }
  const ptr = ARENA_BASE + aligned;
  memory.fill(ptr, 0, byteLen);
  arenaOffset = aligned + byteLen;
  return ptr;
}

export function arenaAllocF32(count: i32): usize {
  return arenaAllocBytes(<usize>count << 2);
}

export function arenaAllocI32(count: i32): usize {
  return arenaAllocBytes(<usize>count << 2);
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
    this.s += 0x9E3779B97F4A7C15;
    let z = this.s;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
  }

  nextUnit(): f32 {
    return <f32>(<f64>(this.nextU64() >> 40) / 16777216.0);
  }

  nextGaussian(sigma: f32): f32 {
    let u1 = this.nextUnit();
    if (u1 < 1.0e-6) u1 = 1.0e-6;
    const u2 = this.nextUnit();
    return sigma * Mathf.sqrt(-2.0 * Mathf.log(u1)) * Mathf.cos(2.0 * Mathf.PI * u2);
  }
}
