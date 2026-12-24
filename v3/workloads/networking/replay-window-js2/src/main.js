const latestArr = new Int32Array(16);
const arrivals = new Int32Array(16 * 48);

export function compilerChecksum() {
  let digest = 17;
  for (let k = 0; k < 16; k++) {
    latestArr[k] = 65515 + k;
  }
  arrivals.fill(-1);
  for (let tick = 0; tick < 4832; tick++) {
    const lane = (13 * tick + ((tick / 21) | 0)) & 15;
    let sequence = 65500 + ((tick / 5) | 0) + lane;
    if (tick % 11 < 3) {
      sequence -= (9 * tick) % 55;
    }
    const latest = latestArr[lane];
    const slot = lane * 48 + (sequence % 48);
    let status = 1;
    if (sequence <= latest - 48) {
      status = 3;
    } else if (arrivals[slot] === sequence) {
      status = 2;
    } else {
      status = 1;
      if (sequence > latest) {
        latestArr[lane] = sequence;
      }
      arrivals[slot] = sequence;
    }
    digest = (digest * 31 + 3 * lane + 113 * status + ((sequence & 65535) % 149)) % 16777213;
  }
  return digest >>> 0;
}
