const MOD = 16777213;
const mQueue = new Int32Array(1024);
const mSpeed = new Int32Array(1024);
const mHeat = new Int32Array(1024);
const mRem = new Int32Array(1024);
const mDef = new Int32Array(1024);
const mComp = new Int32Array(1024);
const queued = new Int32Array(64);

function __workloadChecksum() {
  for (let i = 0; i < 1024; i++) {
    mQueue[i] = i & 63;
    mSpeed[i] = 1 + ((7 * i) % 13);
    mHeat[i] = i % 31;
    mRem[i] = i % 53;
    mDef[i] = 0;
    mComp[i] = 0;
  }
  queued.fill(0);

  let checksum = 17;
  for (let tick = 0; tick < 72; tick++) {
    for (let cell = 0; cell < 64; cell++) {
      queued[cell] += (31 * cell + 17 * tick) % 109;
    }
    let digest = 17;
    for (let i = 0; i < 1024; i++) {
      let heat = mHeat[i];
      let rem = mRem[i];
      let def = mDef[i];
      let comp = mComp[i];
      if (heat >= 90) {
        heat -= 18;
      } else {
        const q = mQueue[i];
        if (rem === 0) {
          const cap = 12 + ((17 * q + tick) % 31);
          const avail = queued[q];
          rem = avail < cap ? avail : cap;
          queued[q] = avail - rem;
        }
        const spd = mSpeed[i];
        const processed = rem < spd ? rem : spd;
        rem -= processed;
        if (processed !== 0) {
          heat += processed + 2;
          let faults = (3 * heat + 11 * tick + q) % (processed + 1);
          if (heat < 50) {
            faults >>= 2;
          }
          def += faults;
          comp += processed - faults;
          queued[(q + 17) & 63] += faults;
        } else {
          heat >>= 1;
        }
      }
      mHeat[i] = heat;
      mRem[i] = rem;
      mDef[i] = def;
      mComp[i] = comp;
      digest = (31 * digest + rem + 3 * comp + 11 * def + 7 * heat) % MOD;
    }
    for (let cell = 0; cell < 64; cell++) {
      digest = (31 * digest + queued[cell]) % MOD;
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
