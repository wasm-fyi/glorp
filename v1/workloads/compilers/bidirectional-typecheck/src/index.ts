import {
  runBlameDiagnosticsTests,
  runLatticeAndSubtypingTests,
  runValidProgram,
} from "./corpus";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

export function benchmark(): u64 {
  let checksum: u64 = 0xcbf29ce484222325;

  const latHash = runLatticeAndSubtypingTests();
  if (latHash == 0) return 0xDEAD0001;
  checksum = mix64(checksum, latHash);

  for (let round: i32 = 0; round < 16; round++) {
    const progHash = runValidProgram(round);
    if (progHash == 0) return 0xDEAD0002 | <u64>round;
    checksum = mix64(checksum, progHash);

    const blameHash = runBlameDiagnosticsTests();
    if (blameHash == 0) return 0xDEAD0003 | <u64>round;
    checksum = mix64(checksum, blameHash);
  }

  return checksum;
}
