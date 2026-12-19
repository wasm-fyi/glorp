import "./abort";
import { initStandardBlueZones } from "./hints";
import { getGlyphLen, getGlyphPtr, initCharStringCorpus, NUM_GLYPHS } from "./corpus";
import { evaluatePathAndRasterize, getGlyphWidth } from "./flatten";
import { vmExecuteCharString } from "./vm";

export function benchmark(): u64 {
  initStandardBlueZones();
  initCharStringCorpus();

  let checksum: u64 = 14695981039346656037;

  for (let p: i32 = 0; p < 3; p++) {
    const ppem: f32 = p === 0 ? 16.0 : (p === 1 ? 28.0 : 48.0);
    const scale = ppem / 1000.0;
    const useHints = (p < 2);

    for (let g: i32 = 0; g < NUM_GLYPHS; g++) {
      const ptr = getGlyphPtr(g);
      const len = getGlyphLen(g);
      const ops = vmExecuteCharString(ptr, len, scale, useHints, 500.0);
      const gHash = evaluatePathAndRasterize(36.0 / 1000.0);
      checksum ^= gHash;
      checksum *= 1099511628211;
      checksum ^= <u64><u32>ops;
      checksum *= 1099511628211;
      checksum ^= <u64><u32><i32>getGlyphWidth();
      checksum *= 1099511628211;
    }
  }

  return checksum;
}
