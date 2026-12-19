import "./abort";
import { hashNpcs, initUtilityCatalog, resetNpcs, tickNpcSelector } from "./selector";

export function benchmark(): u64 {
  initUtilityCatalog();
  resetNpcs();

  let checksum: u64 = 14695981039346656037;
  for (let tick: i32 = 0; tick < 160; tick++) {
    tickNpcSelector(tick);
    if ((tick & 15) == 15) {
      checksum = hashNpcs(checksum);
    }
  }
  return hashNpcs(checksum);
}
