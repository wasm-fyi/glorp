// Benchmark entrypoint: xxHash64 & XXH3-64 reference checks + SMHasher avalanche suite.

import { SANITY_BUF_SIZE, fillTestBuffer, verifyReferenceVectors, runSmhasherAvalanche } from "./avalanche";
import { xxh64, xxh64Reset, xxh64Update, xxh64Digest } from "./xxhash64";
import { xxh3_64, xxh3_64_withSeed, xxh3_64_withSecret } from "./xxh3";

const WORK_BUF_SIZE: i32 = 4096;
const WORK_BUF: usize = memory.data(WORK_BUF_SIZE);
const CHUNK_COUNT: i32 = 8;
const CHUNK_SIZES: usize = memory.data<i32>([31, 63, 127, 255, 511, 1023, 2049, 4096]);

export function benchmark(): u64 {
  // Re-initialize static linear-memory workspace deterministically on every call.
  fillTestBuffer(WORK_BUF, WORK_BUF_SIZE);

  // 1. Official xxHash v0.8.2 sanity-check vectors (XXH64 one-shot/streaming + XXH3-64 seeded/secret).
  const vecDigest: u64 = verifyReferenceVectors(WORK_BUF);
  if ((vecDigest >>> 48) == 0xDEAD) return vecDigest;

  // 2. Full SMHasher bit-flip avalanche verification across small (8..64B) and striped (256..512B) inputs.
  const avalancheDigest: u64 = runSmhasherAvalanche(WORK_BUF);
  if ((avalancheDigest >>> 48) == 0xDEAD) return avalancheDigest;

  // 3. Striped multi-block ingestion and streaming chunk-boundary verification up to 4 KiB.
  let multiDigest: u64 = vecDigest ^ rotl<u64>(avalancheDigest, 13);

  for (let i: i32 = 0; i < CHUNK_COUNT; i++) {
    const len: i32 = load<i32>(CHUNK_SIZES + <usize>(i << 2));
    const seed: u64 = 0xD6E8FEB86659FD93 + <u64>i;

    const h64One: u64 = xxh64(WORK_BUF, len, seed);
    xxh64Reset(seed);
    let offset: i32 = 0;
    const step: i32 = 17 + i * 5;
    while (offset < len) {
      const take: i32 = offset + step <= len ? step : len - offset;
      xxh64Update(WORK_BUF + <usize>offset, take);
      offset += take;
    }
    if (xxh64Digest() != h64One) return 0xDEAD0A0000000000 | <u64><u32>i;

    const h3Default: u64 = xxh3_64(WORK_BUF, len);
    const h3Seeded: u64 = xxh3_64_withSeed(WORK_BUF, len, seed);
    const h3Secret: u64 = xxh3_64_withSecret(WORK_BUF, len, WORK_BUF + 19, 192);

    multiDigest ^= rotl<u64>(h64One ^ h3Default, (i * 7) & 63);
    multiDigest += rotl<u64>(h3Seeded ^ h3Secret, (i * 11) & 63);
  }

  // Ensure sanity buffer size symbol stays linked & checksum never collides with 0xDEAD sentinel.
  const finalHash: u64 = multiDigest ^ <u64><u32>SANITY_BUF_SIZE;
  return finalHash;
}
