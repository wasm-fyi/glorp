import "./abort";
import { buildAndCompressIndex, decodeAndQueryIndex } from "./posting_index";

export function benchmark(): u64 {
  const compressedBytes = buildAndCompressIndex();
  const queryDigest = decodeAndQueryIndex();
  return (queryDigest ^ compressedBytes) * 0x100000001b3;
}
