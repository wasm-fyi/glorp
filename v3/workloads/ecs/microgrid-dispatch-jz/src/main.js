const N = 3072;
const priority = new Int32Array(N);
const rated = new Int32Array(N);
const shade = new Int32Array(N);
const energy = new Int32Array(N);
const capacity = new Int32Array(N);
const rate = new Int32Array(N);
const baseDemand = new Int32Array(N);
const outages = new Int32Array(N);
const delivered = new Int32Array(N);

const busMembers = new Int32Array(32 * 96);
const busOrdered = new Int32Array(32 * 96);
const busCounts = new Int32Array(32);

function __workloadChecksum() {
  const modulus = 16777213;
  busCounts.fill(0);
  for (let i = 0; i < N; i++) {
    priority[i] = (i >> 5) % 3;
    rated[i] = (13 * i) % 61;
    shade[i] = (17 * i) & 31;
    energy[i] = (7 * i) % 49;
    capacity[i] = 49 + (i % 43);
    rate[i] = 3 + (i % 11);
    baseDemand[i] = 2 + ((7 * i) % 31);
    outages[i] = 0;
    delivered[i] = 0;
    const b = i & 31;
    const idx = busCounts[b];
    busMembers[b * 96 + idx] = i;
    busCounts[b] = idx + 1;
  }

  for (let b = 0; b < 32; b++) {
    const base = b * 96;
    let pos = 0;
    for (let j = 0; j < 96; j++) {
      const c = busMembers[base + j];
      if (priority[c] === 0) {
        busOrdered[base + pos++] = c;
      }
    }
    for (let j = 0; j < 96; j++) {
      const c = busMembers[base + j];
      if (priority[c] !== 0) {
        busOrdered[base + pos++] = c;
      }
    }
  }

  let checksum = 17;
  for (let tick = 0; tick < 72; tick++) {
    const tickDiv9 = (tick / 9) | 0;
    for (let bus = 0; bus < 32; bus++) {
      const base = bus * 96;
      const cloud = (7 * bus + 29 * tick + 3 * tickDiv9) % 73;
      let available = 0;
      for (let j = 0; j < 96; j++) {
        const c = busMembers[base + j];
        const sun = 100 - cloud - shade[c];
        if (sun > 0) {
          available += ((rated[c] * sun) / 100) | 0;
        }
      }
      if (cloud > 50) {
        for (let j = 0; j < 96; j++) {
          const c = busMembers[base + j];
          const e = energy[c];
          const r = rate[c];
          const discharge = r < e ? r : e;
          energy[c] = e - discharge;
          available += discharge;
        }
      }
      const extraDemand = (7 * tick + bus) % 12;
      for (let j = 0; j < 96; j++) {
        const c = busOrdered[base + j];
        const demand = baseDemand[c] + extraDemand;
        const deliv = demand < available ? demand : available;
        delivered[c] = deliv;
        if (deliv < demand) {
          outages[c]++;
        }
        available -= deliv;
      }
      for (let j = 0; j < 96; j++) {
        const c = busMembers[base + j];
        const room = capacity[c] - energy[c];
        const r = rate[c];
        let charge = room < r ? room : r;
        if (available < charge) charge = available;
        energy[c] += charge;
        available -= charge;
      }
    }
    let digest = 17 + tick;
    for (let i = 0; i < N; i++) {
      digest = (31 * digest + 13 * energy[i] + 17 * outages[i] + 7 * delivered[i]) % modulus;
    }
    checksum = (31 * checksum + digest) % modulus;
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
