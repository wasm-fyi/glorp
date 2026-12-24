const levels = new Int32Array(46 * 56);
const corners = new Int32Array(5);
const crossings = new Int32Array(4);

function floorDiv(a, b) {
  let q = (a / b) | 0;
  if (a % b !== 0 && (a < 0) !== (b < 0)) {
    q -= 1;
  }
  return q;
}

function __workloadChecksum() {
  let checksum = 17;
  for (let sheet = 0; sheet < 39; sheet++) {
    const phase = 29 * sheet;
    for (let row = 0; row < 46; row++) {
      const dr = row - 29;
      const dr2 = dr * dr;
      const rowBase = row * 56;
      for (let col = 0; col < 56; col++) {
        const dc = col - 20;
        levels[rowBase + col] =
          ((dc * dc + dr2 + 31 * row + 2 * col * row + phase) % 317) -
          100 +
          ((11 * col + 17 * row + 19 * sheet) % 61);
      }
    }
    for (let contour = 0; contour < 7; contour++) {
      const height = -24 + 41 * contour + (sheet % 11);
      for (let row = 0; row < 45; row++) {
        const rowBase = row * 56;
        const nextBase = rowBase + 56;
        for (let col = 0; col < 55; col++) {
          const cell = rowBase + col;
          const c0 = levels[cell];
          const c1 = levels[cell + 1];
          const c2 = levels[nextBase + col + 1];
          const c3 = levels[nextBase + col];
          corners[0] = c0;
          corners[1] = c1;
          corners[2] = c2;
          corners[3] = c3;
          corners[4] = c0;
          let count = 0;
          for (let face = 0; face < 4; face++) {
            const near = corners[face];
            const far = corners[face + 1];
            const low = near < far ? near : far;
            const high = near < far ? far : near;
            if (low < height && height <= high) {
              crossings[count++] = face * 65 + floorDiv(64 * (height - near), far - near);
            }
          }
          if (count === 2) {
            checksum = (31 * checksum + 13 * crossings[0] + 17 * crossings[1] + cell) % 16777213;
          } else if (count === 4) {
            const centerGe = c0 + c1 + c2 + c3 >= 4 * height;
            const corner0Ge = c0 >= height;
            if (centerGe === corner0Ge) {
              checksum = (31 * checksum + 13 * crossings[0] + 17 * crossings[1] + cell) % 16777213;
              checksum = (31 * checksum + 13 * crossings[2] + 17 * crossings[3] + cell) % 16777213;
            } else {
              checksum = (31 * checksum + 13 * crossings[0] + 17 * crossings[3] + cell) % 16777213;
              checksum = (31 * checksum + 13 * crossings[1] + 17 * crossings[2] + cell) % 16777213;
            }
          }
        }
      }
      checksum = (31 * checksum + height + 100) % 16777213;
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
