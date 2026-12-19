import "./abort";
import { hashGuardsState, resetGuards, stepGuards, stepIntruder } from "./guard_ai";
import { initFacilityMap } from "./map";

export function benchmark(): u64 {
  let checksum: u64 = 14695981039346656037;

  for (let variant: i32 = 0; variant < 2; variant++) {
    initFacilityMap(variant);
    resetGuards(variant);

    for (let tick: i32 = 0; tick < 640; tick++) {
      stepIntruder(tick, variant);
      stepGuards(tick);
      if ((tick & 63) == 63) {
        checksum = hashGuardsState(checksum);
      }
    }
    checksum = hashGuardsState(checksum);
  }

  return checksum;
}
