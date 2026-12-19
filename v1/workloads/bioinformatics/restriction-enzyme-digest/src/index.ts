import { initEnzymeTables } from "./enzymes";
import { runDigestSuite } from "./digest";

export function benchmark(): u64 {
  initEnzymeTables();
  return runDigestSuite();
}
