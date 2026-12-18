// Procedural multi-length pattern & streaming text corpus generator.

export const TEXT_BUF_CAP: usize = 20480;
export const TEXT_BUF_PTR: usize = memory.data(20480);
export const SCRATCH_PAT_PTR: usize = memory.data(128);

let rngState: u64 = 0x123456789ABCDEF1;

export function seedRng(s: u64): void {
  rngState = s == 0 ? 0x9E3779B97F4A7C15 : s;
}

@inline
export function nextU64(): u64 {
  let z = rngState;
  z += 0x9E3779B97F4A7C15;
  rngState = z;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

// Fill SCRATCH_PAT_PTR with a deterministic pattern of length `len` using printable ASCII alphabet.
export function generatePattern(patIdx: i32, len: u32): void {
  const alphabetBase: u8 = 0x61; // 'a'..'p' (16-char dense alphabet increases realistic collisions)
  for (let i: u32 = 0; i < len; i++) {
    const r = nextU64();
    const ch = <u8>(alphabetBase + <u8>((r + <u64>patIdx * 7 + <u64>i * 13) & 15));
    store<u8>(SCRATCH_PAT_PTR + <usize>i, ch);
  }
}

// Build a deterministic streaming text corpus of `totalLen` bytes containing both background noise
// and planted patterns from the pattern arena (including overlapping & near-collision prefixes).
export function generateTextCorpus(
  totalLen: usize,
  patArenaPtr: usize,
  patOffsetsPtr: usize,
  patLensPtr: usize,
  patCount: i32
): void {
  const alphabetBase: u8 = 0x61;
  for (let i: usize = 0; i < totalLen; i++) {
    const r = nextU64();
    store<u8>(TEXT_BUF_PTR + i, <u8>(alphabetBase + <u8>(r & 15)));
  }

  // Plant patterns at deterministic strides so many cross chunk boundaries.
  let cursor: usize = 11;
  let k: i32 = 0;
  while (cursor + 48 < totalLen && patCount > 0) {
    const pIdx = (k * 17 + 3) % patCount;
    const pOff = load<u32>(patOffsetsPtr + <usize>pIdx * 4);
    const pLen = load<u32>(patLensPtr + <usize>pIdx * 4);
    for (let j: u32 = 0; j < pLen; j++) {
      let b = load<u8>(patArenaPtr + <usize>pOff + <usize>j);
      // Every 5th occurrence, mutate last byte to create near-miss prefix traffic.
      if ((k % 5) == 4 && j + 1 == pLen) {
        b = <u8>(0x61 + (((b - 0x61) + 1) & 15));
      }
      store<u8>(TEXT_BUF_PTR + cursor + <usize>j, b);
    }
    cursor += <usize>pLen + 31 + <usize>((nextU64() & 63));
    k += 1;
  }
}
