const slotPage = new Int32Array(27);
const pinned = new Uint8Array(176);
const changed = new Uint8Array(176);

function __workloadChecksum() {
  let result = 17;
  for (let tenant = 0; tenant < 53; tenant++) {
    for (let i = 0; i < 27; i++) slotPage[i] = -1;
    for (let i = 0; i < 176; i++) {
      pinned[i] = 0;
      changed[i] = 0;
    }
    let head = 0;
    for (let step = 0; step < 2411; step++) {
      const phase = (((step / 113) | 0) + 5 * tenant) & 7;
      const page = (17 * phase + 13 * step + ((step / 41) | 0) * 31) % 176;
      let found = 0;
      for (let i = 0; i < 27; i++) {
        if (slotPage[i] === page) {
          found = 1;
          break;
        }
      }
      let outcome = 1;
      if (found === 0) {
        outcome = 5;
        while (slotPage[head] >= 0 && pinned[slotPage[head]] !== 0) {
          pinned[slotPage[head]] = 0;
          head += 1;
          if (head === 27) head = 0;
        }
        const evicted = slotPage[head];
        if (evicted >= 0 && changed[evicted] !== 0) {
          changed[evicted] = 0;
          outcome += 17;
        }
        slotPage[head] = page;
        head += 1;
        if (head === 27) head = 0;
      }
      pinned[page] = 1;
      if ((step + 7 * tenant) % 31 < 7) {
        changed[page] = 1;
      }
      result = (result * 31 + 11 * page + 7 * outcome + head) % 16777213;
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
