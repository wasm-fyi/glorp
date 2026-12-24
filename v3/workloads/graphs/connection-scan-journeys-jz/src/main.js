const outCount = new Int32Array(48);
const outOffset = new Int32Array(48);
const outCursor = new Int32Array(48);
const outDepart = new Int32Array(768);
const outArrive = new Int32Array(768);
const outEnd = new Int32Array(768);
const legStart = new Int32Array(768);
const legDepart = new Int32Array(768);
const legArrive = new Int32Array(768);
const legEnd = new Int32Array(768);
const bestTime = new Int32Array(48);
const bestTrips = new Int32Array(48);
const settled = new Uint8Array(48);

function __workloadChecksum() {
  let checksum = 17;
  for (let timetable = 0; timetable < 23; timetable++) {
    for (let s = 0; s < 48; s++) outCount[s] = 0;
    for (let leg = 0; leg < 768; leg++) {
      const start = (13 * leg + 29 * timetable + 7 * ((leg / 17) | 0)) % 48;
      const hops = 1 + (11 * leg + 5 * timetable) % 15;
      const depart = 3 * leg + (leg + timetable) % 3;
      const arrive = depart + 9 + 2 * hops + (7 * leg + timetable) % 37;
      legStart[leg] = start;
      legDepart[leg] = depart;
      legArrive[leg] = arrive;
      legEnd[leg] = (start + hops) % 48;
      outCount[start] += 1;
    }
    let acc = 0;
    for (let s = 0; s < 48; s++) {
      outOffset[s] = acc;
      outCursor[s] = acc;
      acc += outCount[s];
    }
    for (let leg = 0; leg < 768; leg++) {
      const s = legStart[leg] | 0;
      const idx = outCursor[s] | 0;
      outCursor[s] = idx + 1;
      outDepart[idx] = legDepart[leg] | 0;
      outArrive[idx] = legArrive[leg] | 0;
      outEnd[idx] = legEnd[leg] | 0;
    }
    for (let query = 0; query < 81; query++) {
      const source = (13 * query + 11 * timetable) % 48;
      const first = (29 * query + 73 * timetable) % 1320;
      for (let s = 0; s < 48; s++) {
        bestTime[s] = 8192;
        bestTrips[s] = 1024;
        settled[s] = 0;
      }
      bestTime[source] = first;
      bestTrips[source] = 0;

      for (let iter = 0; iter < 48; iter++) {
        let stop = -1;
        let minT = 8192;
        let minTr = 1024;
        for (let s = 0; s < 48; s++) {
          if (settled[s] !== 0) continue;
          const bt = bestTime[s];
          const btr = bestTrips[s];
          if (bt < minT || (bt === minT && btr < minTr)) {
            minT = bt;
            minTr = btr;
            stop = s;
          }
        }
        if (stop === -1) break;
        settled[stop] = 1;

        const threshold = minT + (minTr !== 0 ? 4 + stop % 7 : 0);
        let lo = outOffset[stop];
        const hiEnd = lo + outCount[stop];
        let hi = hiEnd;
        while (lo < hi) {
          const mid = (lo + hi) >> 1;
          if (outDepart[mid] < threshold) {
            lo = mid + 1;
          } else {
            hi = mid;
          }
        }
        const nextTrips = minTr + 1;
        for (let i = lo; i < hiEnd; i++) {
          const end = outEnd[i] | 0;
          const arr = outArrive[i] | 0;
          if (arr < bestTime[end] || (arr === bestTime[end] && nextTrips < bestTrips[end])) {
            bestTime[end] = arr;
            bestTrips[end] = nextTrips;
          }
        }
      }
      for (let stop = 0; stop < 48; stop++) {
        const t = bestTime[stop];
        const value = t === 8192 ? 41 + stop : t - first + 101 * bestTrips[stop];
        checksum = (31 * checksum + value) % 16777213;
      }
    }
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
