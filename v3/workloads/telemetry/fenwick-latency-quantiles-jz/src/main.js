const MOD = 16777213;
const bit = new Int32Array(1025);
const ring = new Int32Array(113);

function bitAdd(idx, delta) {
  let i = idx;
  while (i <= 1024) {
    bit[i] += delta;
    i += i & -i;
  }
}

function bitKth(k) {
  let pos = 0;
  let sum = 0;
  for (let step = 512; step > 0; step >>= 1) {
    const next = pos + step;
    if (sum + bit[next] < k) {
      sum += bit[next];
      pos = next;
    }
  }
  return pos;
}

function __workloadChecksum() {
  let digest = 17;
  for (let region = 0; region < 61; region++) {
    bit.fill(0);
    let rPos = 0;
    for (let sample = 0; sample < 931; sample++) {
      let latency = (17 * sample + ((sample / 11) | 0) * (31 + region) + 49 * region) % 607;
      if ((region + ((sample / 31) | 0)) % 13 < 3) {
        latency += 411;
      }
      if (sample >= 113) {
        bitAdd(ring[rPos] + 1, -1);
      }
      ring[rPos] = latency;
      rPos++;
      if (rPos === 113) rPos = 0;
      bitAdd(latency + 1, 1);

      if (sample >= 112 && sample % 7 === 0) {
        const r56 = bitKth(57);
        const r107 = bitKth(108);
        const r111 = bitKth(112);
        digest = (31 * digest + 17 * r56 + 7 * r107 + r111) % MOD;
      }
    }
  }
  return digest >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
