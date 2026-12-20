// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.
const amplitude = new StaticArray<i32>(88);
const target_amp = new StaticArray<i32>(88);
const release_tick = new StaticArray<i32>(88);
export function benchmark(): i32 {
  let digest = 17;
  let performance = 0;
  while (performance < 45) {
    memory.fill(changetype<usize>(amplitude), 0, 88 * sizeof<i32>());
    memory.fill(changetype<usize>(release_tick), 0, 88 * sizeof<i32>());
    let note = 0;
    let tick = 0;
    while (tick < 240) {
      let attack = (17 * tick + 11 * performance) % 88;
      amplitude[attack] = 370 + (19 * tick + 17 * performance) % 600;
      release_tick[attack] = tick + 3 + tick % 17;
      let pedal = (tick / 7 + performance) % 5;
      note = 0;
      while (note < 88) {
        let level = amplitude[note];
        if (tick >= release_tick[note]) {
          level = level * (7 + pedal) / 13;
        } else {
          level = level * 17 / 19;
        }
        if (note >= 12 && pedal >= 3) {
          level = level + amplitude[note - 12] / 19;
        }
        target_amp[note] = level;
        note = note + 1;
      }
      note = 0;
      let envelope = 0;
      while (note < 88) {
        amplitude[note] = target_amp[note];
        envelope = envelope + amplitude[note] * (1 + note % 7);
        note = note + 1;
      }
      if (tick % 6 == 5) {
        digest = mix(digest, envelope);
      }
      tick = tick + 1;
    }
    performance = performance + 1;
  }
  return digest;
}
