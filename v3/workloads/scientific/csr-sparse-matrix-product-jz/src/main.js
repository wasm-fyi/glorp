const leftRowPtr = new Int32Array(45);
const leftCol = new Int32Array(44 * 57);
const leftVal = new Int32Array(44 * 57);
const rightMat = new Int32Array(49 * 57);

function __workloadChecksum() {
  let digest = 17;
  for (let trial = 0; trial < 71; trial++) {
    let nnz = 0;
    for (let r = 0; r < 44; r++) {
      leftRowPtr[r] = nnz;
      for (let c = 0; c < 57; c++) {
        if ((37 * r + 19 * c + 11 * trial + r * c) % 53 < 13) {
          const v = (31 * r + 61 * c + 17 * trial) % 25 - 12;
          if (v !== 0) {
            leftCol[nnz] = c;
            leftVal[nnz] = v;
            nnz += 1;
          }
        }
      }
    }
    leftRowPtr[44] = nnz;

    for (let c = 0; c < 49; c++) {
      const base = c * 57;
      for (let r = 0; r < 57; r++) {
        if ((61 * r + 11 * c + 17 * trial + r * c) % 67 < 15) {
          rightMat[base + r] = (13 * r + 29 * c + 37 * trial) % 31 - 15;
        } else {
          rightMat[base + r] = 0;
        }
      }
    }

    for (let row = 0; row < 44; row++) {
      const start = leftRowPtr[row];
      const end = leftRowPtr[row + 1];
      let entryCount = 0;
      for (let col = 0; col < 49; col++) {
        const rBase = col * 57;
        let acc = 0;
        for (let p = start; p < end; p++) {
          acc += leftVal[p] * rightMat[rBase + leftCol[p]];
        }
        if (acc !== 0) {
          digest = (31 * digest + 60001 + acc + 31 * col) % 16777213;
          entryCount += 1;
        }
      }
      digest = (31 * digest + entryCount + 7 * row) % 16777213;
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
