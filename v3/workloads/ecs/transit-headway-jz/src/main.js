const MOD = 16777213;
const TRAINS = 384;
const STATIONS = 288;

const tLine = new Int32Array(TRAINS);
const tStop = new Int32Array(TRAINS);
const tTravel = new Int32Array(TRAINS);
const tRiders = new Int32Array(TRAINS);
const tCap = new Int32Array(TRAINS);
const tRev = new Int32Array(TRAINS);

const sWaiting = new Int32Array(STATIONS);
const sNextRelease = new Int32Array(STATIONS);

function __workloadChecksum() {
  for (let i = 0; i < TRAINS; i++) {
    tLine[i] = i % 12;
    tStop[i] = ((i / 12) | 0) % 24;
    tTravel[i] = (7 * i) % 19;
    tRiders[i] = i % 43;
    tCap[i] = 43 + (i % 35);
    tRev[i] = 0;
  }
  for (let i = 0; i < STATIONS; i++) {
    sWaiting[i] = 0;
    sNextRelease[i] = 0;
  }
  let checksum = 17;
  for (let tick = 0; tick < 72; tick++) {
    let digest = 17;
    const tickTerm = 31 * tick + 13 * ((tick / 7) | 0);
    for (let i = 0; i < STATIONS; i++) {
      sWaiting[i] += (17 * i + tickTerm) % 19;
    }
    const tick11 = 11 * tick;
    for (let i = 0; i < TRAINS; i++) {
      const line = tLine[i];
      let stop = tStop[i];
      let travel = tTravel[i];
      let riders = tRiders[i];
      let rev = tRev[i];
      const idx = 24 * line + stop;
      if (travel !== 0) {
        travel--;
      } else if (tick >= sNextRelease[idx]) {
        const wantAlight = (tick11 + 17 * stop + riders) % 21;
        const alight = riders < wantAlight ? riders : wantAlight;
        riders -= alight;
        const space = tCap[i] - riders;
        const waiting = sWaiting[idx];
        const boarding = space < waiting ? space : waiting;
        riders += boarding;
        rev += boarding * (2 + (line & 3));
        sWaiting[idx] = waiting - boarding;
        sNextRelease[idx] = tick + 1 + ((boarding / 17) | 0);
        travel = 2 + ((19 * idx + line) % 9) + ((boarding / 12) | 0);
        stop = stop + 1;
        if (stop === 24) stop = 0;
      }
      tStop[i] = stop;
      tTravel[i] = travel;
      tRiders[i] = riders;
      tRev[i] = rev;
      digest = (31 * digest + 7 * riders + rev + 13 * stop + travel) % MOD;
    }
    for (let i = 0; i < STATIONS; i++) {
      digest = (31 * digest + sWaiting[i]) % MOD;
    }
    checksum = (31 * checksum + digest) % MOD;
  }
  return checksum >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
