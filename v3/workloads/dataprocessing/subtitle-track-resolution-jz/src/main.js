const MOD = 16777213;
const CUES = 385;
const EVENTS = CUES * 2;

const cueStart = new Int32Array(CUES);
const cueRank = new Int32Array(CUES);
const active = new Uint8Array(CUES);
const events = new Int32Array(EVENTS);

function shellSort(arr, n) {
  let gap = 1;
  while (gap < n) {
    gap = gap * 3 + 1;
  }
  while (gap > 1) {
    gap = (gap / 3) | 0;
    for (let i = gap; i < n; i++) {
      const tmp = arr[i];
      let j = i;
      while (j >= gap && arr[j - gap] > tmp) {
        arr[j] = arr[j - gap];
        j -= gap;
      }
      arr[j] = tmp;
    }
  }
}

function __workloadChecksum() {
  let digest = 17;
  for (let programme = 0; programme < 31; programme++) {
    const p19 = 19 + programme;
    const p17 = programme * 17;
    for (let cue = 0; cue < CUES; cue++) {
      const start = (cue * 23 + ((cue / 13) | 0) * p19) % 2951;
      const end = start + 12 + ((cue * 7 + p17) % 111);
      const rank = ((cue + programme) % 4) * 3 + ((((cue / 7) | 0) + programme) % 3);
      cueStart[cue] = start;
      cueRank[cue] = rank;
      active[cue] = 0;
      events[cue * 2] = (start << 10) | (cue << 1) | 1;
      events[cue * 2 + 1] = (end << 10) | (cue << 1);
    }
    shellSort(events, EVENTS);
    let selected = -1;
    let idx = 0;
    while (idx < EVENTS) {
      const tick = events[idx] >> 10;
      while (idx < EVENTS && (events[idx] >> 10) === tick) {
        const ev = events[idx];
        const cue = (ev >> 1) & 511;
        active[cue] = ev & 1;
        idx++;
      }
      let best = -1;
      let bestRank = 1000000;
      let bestStart = -1;
      for (let c = 0; c < CUES; c++) {
        if (active[c] !== 0) {
          const r = cueRank[c];
          const s = cueStart[c];
          if (r < bestRank || (r === bestRank && s > bestStart)) {
            bestRank = r;
            bestStart = s;
            best = c;
          }
        }
      }
      if (best !== selected) {
        digest = (digest * 31 + 13 * (best + 1) + tick) % MOD;
        selected = best;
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
