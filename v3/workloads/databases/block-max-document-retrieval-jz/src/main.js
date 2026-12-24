const normalized = new Int32Array(1536 * 32);
const topScore = new Int32Array(8);
const topDoc = new Int32Array(8);

function __workloadChecksum() {
  let digest = 17;
  for (let edition = 0; edition < 32; edition++) {
    for (let doc = 0; doc < 1536; doc++) {
      const length = 1 + (5 * doc + 11 * edition + ((doc / 41) | 0)) % 19;
      const base = doc * 32;
      const d17 = ((doc / 17) | 0) * 11 + 37 * edition;
      for (let term = 0; term < 32; term++) {
        const raw = (doc * (17 + 4 * term) + 43 * term + d17) % 31 - 14;
        const tf = raw > 0 ? raw : 0;
        const weight = 1 + (13 * term + 3 * edition) % 17;
        normalized[base + term] = ((16 * weight * tf) / (tf + 3 + length)) | 0;
      }
    }
    for (let query = 0; query < 82; query++) {
      const qBase = 13 * query + 17 * edition + 19 * ((query / 11) | 0);
      const t0 = qBase % 32;
      const t1 = (7 + qBase) % 32;
      const t2 = (14 + qBase) % 32;
      const t3 = (21 + qBase) % 32;
      const t4 = (28 + qBase) % 32;
      const t5 = (35 + qBase) % 32;
      for (let k = 0; k < 8; k++) {
        topScore[k] = -1;
        topDoc[k] = 1536;
      }
      for (let doc = 0; doc < 1536; doc++) {
        const base = doc * 32;
        const score =
          normalized[base + t0] +
          normalized[base + t1] +
          normalized[base + t2] +
          normalized[base + t3] +
          normalized[base + t4] +
          normalized[base + t5];
        if (score > topScore[7] || (score === topScore[7] && doc < topDoc[7])) {
          let pos = 7;
          while (pos > 0 && (score > topScore[pos - 1] || (score === topScore[pos - 1] && doc < topDoc[pos - 1]))) {
            topScore[pos] = topScore[pos - 1];
            topDoc[pos] = topDoc[pos - 1];
            pos--;
          }
          topScore[pos] = score;
          topDoc[pos] = doc;
        }
      }
      for (let k = 0; k < 8; k++) {
        digest = (31 * digest + 13 * topDoc[k] + 17 * topScore[k]) % 16777213;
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
