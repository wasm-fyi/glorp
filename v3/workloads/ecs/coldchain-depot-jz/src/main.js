const N = 1344;
const roomDepot = new Int32Array(N);
const roomTemp = new Int32Array(N);
const roomTarget = new Int32Array(N);
const roomQty = new Int32Array(N);
const roomAge = new Int32Array(N);
const roomSpoiled = new Int32Array(N);
const roomShipped = new Int32Array(N);
const budgets = new Int32Array(24);

function __workloadChecksum() {
  for (let i = 0; i < N; i++) {
    roomDepot[i] = i % 24;
    roomTemp[i] = 10 + (11 * i) % 21;
    roomTarget[i] = 11 + i % 13;
    roomQty[i] = 30 + (19 * i) % 65;
    roomAge[i] = i % 7;
    roomSpoiled[i] = 0;
    roomShipped[i] = 0;
  }
  const modulus = 16777213;
  let checksum = 17;
  for (let tick = 0; tick < 72; tick++) {
    for (let depot = 0; depot < 24; depot++) {
      budgets[depot] = 130 + (37 * depot + 29 * tick) % 613;
    }
    let digest = 17 + tick;
    for (let i = 0; i < N; i++) {
      const depot = roomDepot[i];
      let temp = roomTemp[i];
      let qty = roomQty[i];
      let age = roomAge[i];
      let spoiled = roomSpoiled[i];
      let shipped = roomShipped[i];

      temp += (17 * depot + 11 * tick + qty) % 15 + ((qty / 24) | 0);
      let cooling = temp - roomTarget[i];
      if (cooling < 0) cooling = 0;
      if (cooling > 17) cooling = 17;
      if (cooling > budgets[depot]) cooling = budgets[depot];
      budgets[depot] -= cooling;
      temp -= cooling;
      age += 1;

      if (temp > 30 && age > 4) {
        let loss = 1 + ((temp - 28) >> 1);
        if (loss > qty) loss = qty;
        spoiled += loss;
        qty -= loss;
      }
      if ((depot + age) % 7 === 0) {
        let outgoing = (7 * tick + 11 * depot) % 29;
        if (outgoing > qty) outgoing = qty;
        qty -= outgoing;
        shipped += outgoing;
      }
      if (qty < 12) {
        qty = 30 + (13 * depot + 17 * tick) % 65;
        age = 0;
      }
      roomTemp[i] = temp;
      roomQty[i] = qty;
      roomAge[i] = age;
      roomSpoiled[i] = spoiled;
      roomShipped[i] = shipped;

      digest = (31 * digest + temp + 3 * qty + 7 * spoiled + 13 * shipped + cooling) % modulus;
    }
    for (let depot = 0; depot < 24; depot++) {
      digest = (31 * digest + budgets[depot]) % modulus;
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
