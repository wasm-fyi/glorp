const candidateLow = new Int32Array(96);
const candidateHigh = new Int32Array(96);
const previousScore = new Int32Array(96);
const nextScore = new Int32Array(96);

function __workloadChecksum() {
  let digest = 17;
  for (let piece = 0; piece < 28; piece++) {
    candidateLow.fill(0);
    candidateHigh.fill(0);
    previousScore.fill(0);
    for (let beat = 0; beat < 384; beat++) {
      const root = (beat * 17 + ((beat / 5) | 0) * 3 + piece * 11) % 12;
      const quality = (((beat / 7) | 0) + piece * 11) % 4;
      const phrase = beat & 15;
      for (let item = 0; item < 96; item++) {
        const low = 39 + root + ((item * 7 + piece * 11) % 25);
        const high = low + 7 + ((quality * 71 + item * 17) % 22);
        let score = 1000000;
        if (high - low <= 22 && high < 92) {
          let localCost = (((high / 3) | 0) + ((low / 5) | 0) + quality * 17) % 23;
          if (phrase === 15 && (item & 3) !== 0) {
            localCost += 47;
          }
          if (beat === 0) {
            score = localCost;
          } else {
            for (let prev = 0; prev < 96; prev++) {
              let lowerJump = low - candidateLow[prev];
              if (lowerJump < 0) lowerJump = -lowerJump;
              let upperJump = high - candidateHigh[prev];
              if (upperJump < 0) upperJump = -upperJump;
              if (lowerJump + upperJump < 21) {
                const step = previousScore[prev] + 3 * lowerJump + 5 * upperJump + localCost;
                if (step < score) {
                  score = step;
                }
              }
            }
          }
        }
        nextScore[item] = score;
      }
      let best = 1000000;
      for (let item = 0; item < 96; item++) {
        const low = 39 + root + ((item * 7 + piece * 11) % 25);
        candidateLow[item] = low;
        candidateHigh[item] = low + 7 + ((quality * 71 + item * 17) % 22);
        const s = nextScore[item];
        previousScore[item] = s;
        if (s < best) {
          best = s;
        }
      }
      digest = (digest * 31 + best) % 16777213;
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
