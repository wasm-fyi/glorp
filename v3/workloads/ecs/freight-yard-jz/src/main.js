const MOD = 16777213;
const sCargo = new Int32Array(3072);
const sDest = new Int32Array(3072);
const sUrgency = new Int32Array(3072);
const sLane = new Int32Array(3072);
const sDist = new Int32Array(3072);
const sFuel = new Int32Array(3072);
const sRem = new Int32Array(3072);
const sRejects = new Int32Array(3072);

function __workloadChecksum() {
  for (let i = 0; i < 3072; i++) {
    sCargo[i] = ((i * 41) % 113) + 1;
    sDest[i] = ((i / 7) | 0) % 12;
    sUrgency[i] = ((i / 11) | 0) % 9;
    sLane[i] = i % 12;
    sDist[i] = (i * 11) % 111;
    sFuel[i] = 83 + (i % 79);
    sRem[i] = i % 5;
    sRejects[i] = 0;
  }

  let checksum = 17;
  for (let t = 0; t < 72; t++) {
    let phase = 17 + t;
    for (let i = 0; i < 3072; i++) {
      let cargo = sCargo[i];
      let dest = sDest[i];
      let urgency = sUrgency[i];
      let lane = sLane[i];
      let dist = sDist[i];
      let fuel = sFuel[i];
      let rem = sRem[i];
      let rejects = sRejects[i];

      if (rem === 0) {
        const fuelUsed = ((cargo + 3 * lane + t) % 13) + 1;
        if (fuelUsed > fuel) {
          fuel = 91 + (cargo % 17);
        } else {
          fuel -= fuelUsed;
          const nextDist = dist + urgency + 1;
          if (nextDist >= 120) {
            dist = nextDist - 120;
            lane = (lane + 1 + (urgency % 3)) % 12;
          } else {
            dist = nextDist;
          }
        }
      }

      if (rem !== 0) {
        rem--;
      } else if (lane === dest && dist < 16) {
        const ticket = (t + fuel + urgency) % 7;
        if (ticket < 2) {
          rem = 2 + ticket;
          rejects++;
        } else {
          dest = (dest + 5) % 12;
          urgency = (urgency + 2) % 9;
          cargo = ((cargo * 11 + ticket) % 113) + 1;
        }
      }

      sCargo[i] = cargo;
      sDest[i] = dest;
      sUrgency[i] = urgency;
      sLane[i] = lane;
      sDist[i] = dist;
      sFuel[i] = fuel;
      sRem[i] = rem;
      sRejects[i] = rejects;

      phase = (phase * 31 + dist + 7 * lane + 11 * rejects + cargo + 5 * dest) % MOD;
    }
    checksum = (checksum * 31 + phase) % MOD;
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
