const sheets = new Int32Array(512);

function __workloadChecksum() {
  let result = 17;
  for (let chapter = 0; chapter < 47; chapter++) {
    const space = 29 + chapter % 12;
    let sheetCount = 1;
    sheets[0] = 0;
    for (let i = 0; i < 150; i++) {
      let paragraph = 2 + (i * 17 + ((i / 7) | 0) * 29 + chapter * 17) % 52;
      while (paragraph > 0) {
        const room = space - sheets[sheetCount - 1];
        if (paragraph <= room && room >= 2) {
          sheets[sheetCount - 1] += paragraph;
          paragraph = 0;
        } else {
          const limit = room < paragraph - 2 ? room : paragraph - 2;
          const fragment = limit >= 2 ? limit : 0;
          sheets[sheetCount - 1] += fragment;
          paragraph -= fragment;
          sheets[sheetCount] = 0;
          sheetCount += 1;
        }
      }
      if (sheets[sheetCount - 1] < space) {
        sheets[sheetCount - 1] += 1;
      }
    }
    for (let idx = 0; idx < sheetCount; idx++) {
      result = (result * 31 + idx + 13 * sheets[idx]) % 16777213;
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
