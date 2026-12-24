const MOD = 16777213;
const readings = new Int32Array(1536);
const residuals = new Int32Array(1536);
const packet = new Int32Array(32768);

function __workloadChecksum() {
  let digest = 17;
  for (let recordId = 0; recordId < 24; recordId++) {
    let offset = 0;
    let previous = 1024;
    for (let i = 0; i < 1536; i++) {
      let sample = 960 + ((i / 48) | 0) * 7 + (i % 48) * (1 + ((recordId + ((i / 193) | 0)) % 5));
      sample = sample + ((i * 11 + recordId * 31) % (3 + (((i >> 7) % 17))));
      const delta = sample - previous;
      let code = 2 * delta;
      if (delta < 0) {
        code = 0 - 2 * delta - 1;
      }
      readings[i] = sample;
      residuals[i] = code;
      previous = sample;
    }
    for (let base = 0; base < 1536; base += 48) {
      let sum = 0;
      for (let i = base; i < base + 48; i++) {
        sum += residuals[i];
      }
      let divisor = 1;
      while (divisor * 96 < sum) {
        divisor *= 2;
      }
      packet[offset++] = divisor;
      for (let i = base; i < base + 48; i++) {
        const code = residuals[i];
        let prefix = (code / divisor) | 0;
        while (prefix > 0) {
          packet[offset++] = 0;
          prefix--;
        }
        packet[offset++] = 1;
        const remain = code % divisor;
        let weight = 1;
        while (weight < divisor) {
          packet[offset++] = ((remain / weight) | 0) & 1;
          weight *= 2;
        }
      }
    }
    digest = (digest * 31 + offset) % MOD;
    previous = 1024;
    offset = 0;
    for (let base = 0; base < 1536; base += 48) {
      const divisor = packet[offset++];
      for (let i = base; i < base + 48; i++) {
        let code = 0;
        while (packet[offset] === 0) {
          code += divisor;
          offset++;
        }
        offset++;
        let weight = 1;
        while (weight < divisor) {
          code += weight * packet[offset++];
          weight *= 2;
        }
        let delta = code >> 1;
        if ((code & 1) > 0) {
          delta = 0 - delta - 1;
        }
        previous += delta;
        digest = (digest * 31 + previous + readings[i]) % MOD;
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
