function __workloadChecksum() {
  let digest = 17;
  for (let take = 0; take < 47; take++) {
    let envelope = 0;
    let gain = 4096;
    const threshold = 2400 + (take * 71) % 2900;
    for (let sample = 0; sample < 2048; sample++) {
      const level = (sample * 51 + take * 11 + ((sample / 37) | 0) * 29) % 20001;
      const signal = ((sample * 17 + take * 31 + ((sample / 51) | 0) * 5) % 511 - 255) * 47;
      const response = level > envelope ? 67 : 1;
      envelope = ((envelope * (72 - response) + level * response) / 72) | 0;
      const over = envelope > threshold ? envelope - threshold : 0;
      const target = (envelope < threshold ? envelope : threshold) + (over >> 2);
      const desired = envelope === 0 ? 4096 : (((4096 * target) / envelope) | 0);
      const change = desired < gain ? 14 : 1;
      gain = (gain * (16 - change) + desired * change) >> 4;
      const compressed = ((signal * gain) / 4096) | 0;
      digest = (digest * 31 + compressed + 16000 + envelope % 111) % 16777213;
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
