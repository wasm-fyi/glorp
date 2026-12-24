const cols = new Int32Array(6 * 384);
const truth = new Int32Array(384);
const prediction = new Int32Array(384);
const diff = new Int32Array(384);
const binCount = new Int32Array(32);
const binSum = new Int32Array(32);

function __workloadChecksum() {
  let checksum = 17;
  for (let partition = 0; partition < 23; partition++) {
    for (let f = 0; f < 6; f++) {
      const base = f * 384;
      const mult = 17 + 12 * f;
      const div = 29 + 3 * f;
      const offset = partition * 31 + f * 7;
      for (let row = 0; row < 384; row++) {
        cols[base + row] = (row * mult + ((row / div) | 0) * 13 + offset) & 31;
      }
    }
    for (let row = 0; row < 384; row++) {
      truth[row] =
        2 * cols[2 * 384 + row] +
        3 * cols[4 * 384 + row] +
        cols[5 * 384 + row] +
        (51 * row + 13 * partition) % 23 -
        11;
      prediction[row] = 0;
    }
    for (let round = 0; round < 28; round++) {
      let totalDiff = 0;
      for (let row = 0; row < 384; row++) {
        const d = truth[row] - prediction[row];
        diff[row] = d;
        totalDiff += d;
      }
      let hasBest = 0;
      let bestGain = 0;
      let bestFeat = 0;
      let bestThresh = 0;
      let bestLeftCount = 0;
      let bestLeftSum = 0;
      let bestRightCount = 0;
      let bestRightSum = 0;
      for (let f = 0; f < 6; f++) {
        for (let b = 0; b < 32; b++) {
          binCount[b] = 0;
          binSum[b] = 0;
        }
        const base = f * 384;
        for (let row = 0; row < 384; row++) {
          const b = cols[base + row];
          binCount[b] += 1;
          binSum[b] += diff[row];
        }
        let leftCount = 0;
        let leftSum = 0;
        for (let threshold = 0; threshold < 31; threshold++) {
          leftCount += binCount[threshold];
          leftSum += binSum[threshold];
          const rightCount = 384 - leftCount;
          if (leftCount < 12 || rightCount < 12) continue;
          const rightSum = totalDiff - leftSum;
          const ls = leftSum;
          const rs = rightSum;
          const gain =
            Math.floor((ls * ls) / (leftCount + 7)) +
            Math.floor((rs * rs) / (rightCount + 7));
          if (hasBest === 0 || gain > bestGain) {
            hasBest = 1;
            bestGain = gain;
            bestFeat = f;
            bestThresh = threshold;
            bestLeftCount = leftCount;
            bestLeftSum = leftSum;
            bestRightCount = rightCount;
            bestRightSum = rightSum;
          }
        }
      }
      const leftChange = (bestLeftSum / (2 * bestLeftCount + 7)) | 0;
      const rightChange = (bestRightSum / (2 * bestRightCount + 7)) | 0;
      const bestBase = bestFeat * 384;
      for (let row = 0; row < 384; row++) {
        if (cols[bestBase + row] <= bestThresh) {
          prediction[row] += leftChange;
        } else {
          prediction[row] += rightChange;
        }
      }
      const gainMod = bestGain - Math.floor(bestGain / 2119) * 2119;
      checksum = (31 * checksum + gainMod + 71 * bestFeat + bestThresh) % 16777213;
    }
    for (let row = 0; row < 384; row++) {
      checksum = (31 * checksum + 101 + prediction[row]) % 16777213;
      if (checksum < 0) checksum += 16777213;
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
