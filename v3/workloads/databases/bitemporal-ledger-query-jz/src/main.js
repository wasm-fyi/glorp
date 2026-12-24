const STRIDE = 16;
const accCount = new Int32Array(96);
const verKey = new Int32Array(96 * STRIDE);
const verWritten = new Int32Array(96 * STRIDE);
const verFirst = new Int32Array(96 * STRIDE);
const verLast = new Int32Array(96 * STRIDE);
const verValue = new Int32Array(96 * STRIDE);

function __workloadChecksum() {
  let checksum = 17;
  for (let ledger = 0; ledger < 41; ledger++) {
    for (let a = 0; a < 96; a++) accCount[a] = 0;
    for (let entry = 0; entry < 1056; entry++) {
      const account = (13 * entry + 31 * ledger) % 96;
      const first = (31 * ((entry / 96) | 0) + 11 * (entry % 29) + 13 * ledger) % 733;
      const last = first + 20 + (53 * entry + 19 * ledger) % 247;
      const written = (7 * ((entry / 17) | 0) + 43 * ledger + 13 * (entry % 31)) % 721;
      const value = (331 * entry + 131 * ledger) % 16303 - 7900;
      const key = (written << 11) | entry;
      const base = account * STRIDE;
      let pos = accCount[account];
      accCount[account] = pos + 1;
      while (pos > 0 && verKey[base + pos - 1] < key) {
        verKey[base + pos] = verKey[base + pos - 1];
        verWritten[base + pos] = verWritten[base + pos - 1];
        verFirst[base + pos] = verFirst[base + pos - 1];
        verLast[base + pos] = verLast[base + pos - 1];
        verValue[base + pos] = verValue[base + pos - 1];
        pos--;
      }
      verKey[base + pos] = key;
      verWritten[base + pos] = written;
      verFirst[base + pos] = first;
      verLast[base + pos] = last;
      verValue[base + pos] = value;
    }
    for (let query = 0; query < 913; query++) {
      const current = (37 * query + 19 * ledger + 3 * ((query / 19) | 0)) % 913;
      const cutoff = (61 * query + 131 * ledger) % 721;
      const portfolio = (23 * query + 11 * ledger) % 12;
      let sumVal = 0;
      let countVal = 0;
      for (let account = portfolio; account < 96; account += 12) {
        const base = account * STRIDE;
        const cnt = accCount[account];
        for (let i = 0; i < cnt; i++) {
          const idx = base + i;
          if (verWritten[idx] <= cutoff && verFirst[idx] <= current && current < verLast[idx]) {
            sumVal += verValue[idx];
            countVal++;
            break;
          }
        }
      }
      checksum = (31 * checksum + sumVal + 64000 + 131 * countVal + current) % 16777213;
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
