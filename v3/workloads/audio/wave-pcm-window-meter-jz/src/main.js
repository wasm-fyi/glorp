const MOD = 16777213;
const pcm = new Int32Array(1300);

function __workloadChecksum() {
  let result = 17;
  for (let clip = 0; clip < 69; clip++) {
    const nSamples = 250 + ((clip * 13) % 401);
    const c91 = clip * 91;
    const c47 = clip * 47;
    let len = 0;
    for (let sample = 0; sample < nSamples; sample++) {
      pcm[len++] = (((sample * 137 + c91) % 17001) - 8500) * (1 + (((sample / 101) | 0) % 3));
      pcm[len++] = (((sample * 77 + c47) % 15001) - 7500) * (1 + (((sample / 157) | 0) & 3));
    }
    for (let base = 0; base < len; base += 128) {
      let end = base + 128;
      if (end > len) end = len;
      const winLen = end - base;
      let peak = 0;
      let sumSq = 0.0;
      for (let i = base; i < end; i++) {
        const v = pcm[i];
        const av = v < 0 ? -v : v;
        if (av > peak) peak = av;
        sumSq += v * v;
      }
      const mean = Math.floor(sumSq / winLen);
      let rms = Math.floor(Math.sqrt(mean)) | 0;
      while ((rms + 1) * (rms + 1) <= mean) rms++;
      while (rms * rms > mean) rms--;
      result = (result * 31 + rms * 7 + peak + winLen) % MOD;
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
