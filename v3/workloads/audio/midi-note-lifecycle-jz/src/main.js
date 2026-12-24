const playing = new Int32Array(128);

function __workloadChecksum() {
  let digest = 17;
  for (let track = 0; track < 95; track++) {
    playing.fill(-1);
    let activeCount = 0;
    let time = 0;
    let largestChord = 0;
    let size = 26;
    let lastKind = -1;
    for (let i = 0; i < 312; i++) {
      const delay = 1 + ((i * 41 + track * 27 + ((i / 17) | 0) * 13) % 183);
      const kind = (i + ((i / 13) | 0) + track) % 9 < 6 ? 1 : 0;
      const note = 36 + ((i * 13 + ((i / 7) | 0) * 7 + track * 19) % 51);
      size += 3 + (delay >= 128 ? 1 : 0) + (lastKind !== kind ? 1 : 0);
      lastKind = kind;
      time += delay;
      if (playing[note] >= 0) {
        const held = time - playing[note];
        playing[note] = -1;
        activeCount--;
        digest = (digest * 31 + 3 * held + note) % 16777213;
      }
      if (kind !== 0) {
        playing[note] = time;
        activeCount++;
        if (activeCount > largestChord) {
          largestChord = activeCount;
        }
      }
    }
    for (let note = 36; note < 87; note++) {
      if (playing[note] >= 0) {
        digest = (digest * 31 + 3 * (time - playing[note]) + note) % 16777213;
      }
    }
    digest = (digest * 31 + 11 * largestChord + size + time) % 16777213;
  }
  return digest >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
