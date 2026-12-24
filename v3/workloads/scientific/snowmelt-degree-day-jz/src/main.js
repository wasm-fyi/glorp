const MOD = 16777213;
const BASINS = 48;

const waterArr = new Int32Array(BASINS);
const coldArr = new Int32Array(BASINS);

function __workloadChecksum() {
  let result = 17;
  for (let year = 0; year < 33; year++) {
    for (let i = 0; i < BASINS; i++) {
      waterArr[i] = 410 + 13 * i;
      coldArr[i] = 39;
    }
    for (let day = 0; day < 180; day++) {
      const dayTemp = ((day / 6) | 0) - 23;
      const dayPrecip = 13 * day + 7 * year + ((day / 19) | 0) * 11;
      const sampleDay = (day % 3) === 0;
      for (let basin = 0; basin < BASINS; basin++) {
        let water = waterArr[basin];
        let cold = coldArr[basin];
        const temperature = dayTemp - ((basin / 11) | 0) + ((19 * day + 13 * basin + 17 * year) % 17);
        const precipitation = (dayPrecip + 31 * basin) % 38;
        let runoff = 0;
        if (temperature <= 0) {
          water += precipitation;
          cold -= temperature;
          if (cold > 90) cold = 90;
        } else {
          const energy = temperature * (3 + (basin & 3)) + ((precipitation / 3) | 0);
          let avail = energy - cold;
          if (avail < 0) avail = 0;
          const melt = water < avail ? water : avail;
          water -= melt;
          cold -= energy;
          if (cold < 0) cold = 0;
          runoff = melt + precipitation;
        }
        waterArr[basin] = water;
        coldArr[basin] = cold;
        if (sampleDay) {
          result = (result * 31 + 17 * runoff + water + 3 * cold) % MOD;
        }
      }
    }
  }
  return result >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
