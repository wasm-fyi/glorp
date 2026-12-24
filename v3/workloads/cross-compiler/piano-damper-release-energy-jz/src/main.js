const amplitude = new Int32Array(88);
const targetAmp = new Int32Array(88);
const releaseTick = new Int32Array(88);

function __workloadChecksum() {
  let digest = 17;
  for (let performance = 0; performance < 45; performance++) {
    amplitude.fill(0);
    releaseTick.fill(0);
    for (let tick = 0; tick < 240; tick++) {
      const attack = (17 * tick + 11 * performance) % 88;
      amplitude[attack] = 370 + ((19 * tick + 17 * performance) % 600);
      releaseTick[attack] = tick + 3 + (tick % 17);
      const pedal = (((tick / 7) | 0) + performance) % 5;
      for (let note = 0; note < 88; note++) {
        let level = amplitude[note];
        if (tick >= releaseTick[note]) {
          level = ((level * (7 + pedal)) / 13) | 0;
        } else {
          level = ((level * 17) / 19) | 0;
        }
        if (note >= 12 && pedal >= 3) {
          level += (amplitude[note - 12] / 19) | 0;
        }
        targetAmp[note] = level;
      }
      let envelope = 0;
      for (let note = 0; note < 88; note++) {
        const a = targetAmp[note];
        amplitude[note] = a;
        envelope += a * (1 + (note % 7));
      }
      if (tick % 6 === 5) {
        digest = (digest * 31 + envelope) % 16777213;
      }
    }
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
