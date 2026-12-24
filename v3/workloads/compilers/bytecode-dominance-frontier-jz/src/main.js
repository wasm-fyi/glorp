const predCount = new Int32Array(96);
const predHead = new Int32Array(96);
const predVal = new Int32Array(256);
const predNext = new Int32Array(256);
const dom0 = new Uint32Array(96);
const dom1 = new Uint32Array(96);
const dom2 = new Uint32Array(96);
const domSize = new Int32Array(96);

function popcount32(x) {
  let v = x >>> 0;
  v = v - ((v >>> 1) & 0x55555555);
  v = (v & 0x33333333) + ((v >>> 2) & 0x33333333);
  return (((v + (v >>> 4)) & 0x0f0f0f0f) * 0x01010101) >>> 24;
}

function hasDom(node, bit) {
  if (bit < 32) return (dom0[node] & (1 << bit)) !== 0;
  if (bit < 64) return (dom1[node] & (1 << (bit - 32))) !== 0;
  return (dom2[node] & (1 << (bit - 64))) !== 0;
}

function __workloadChecksum() {
  let digest = 17;
  for (let example = 0; example < 36; example++) {
    for (let i = 0; i < 96; i++) {
      predCount[i] = 0;
      predHead[i] = -1;
    }
    let edgeCount = 0;
    for (let block = 0; block < 95; block++) {
      const nextB = block + 1;
      predVal[edgeCount] = block;
      predNext[edgeCount] = predHead[nextB];
      predHead[nextB] = edgeCount;
      edgeCount += 1;
      predCount[nextB] += 1;

      const jump = 1 + (37 * block + 19 * example + 11 * ((block / 7) | 0)) % 95;
      if (jump !== block && jump !== nextB && (block + example) % 5 !== 0) {
        predVal[edgeCount] = block;
        predNext[edgeCount] = predHead[jump];
        predHead[jump] = edgeCount;
        edgeCount += 1;
        predCount[jump] += 1;
      }
    }

    dom0[0] = 1;
    dom1[0] = 0;
    dom2[0] = 0;
    for (let b = 1; b < 96; b++) {
      dom0[b] = 0xffffffff;
      dom1[b] = 0xffffffff;
      dom2[b] = 0xffffffff;
    }

    let changed = 1;
    while (changed !== 0) {
      changed = 0;
      for (let b = 1; b < 96; b++) {
        let d0 = 0xffffffff;
        let d1 = 0xffffffff;
        let d2 = 0xffffffff;
        let e = predHead[b];
        while (e !== -1) {
          const p = predVal[e];
          d0 &= dom0[p];
          d1 &= dom1[p];
          d2 &= dom2[p];
          e = predNext[e];
        }
        if (b < 32) {
          d0 = (d0 | (1 << b)) >>> 0;
        } else if (b < 64) {
          d1 = (d1 | (1 << (b - 32))) >>> 0;
        } else {
          d2 = (d2 | (1 << (b - 64))) >>> 0;
        }
        d0 >>>= 0;
        d1 >>>= 0;
        d2 >>>= 0;
        if (d0 !== dom0[b] || d1 !== dom1[b] || d2 !== dom2[b]) {
          dom0[b] = d0;
          dom1[b] = d1;
          dom2[b] = d2;
          changed = 1;
        }
      }
    }

    for (let b = 0; b < 96; b++) {
      domSize[b] = popcount32(dom0[b]) + popcount32(dom1[b]) + popcount32(dom2[b]);
    }

    for (let block = 0; block < 96; block++) {
      let parent = 0;
      if (block !== 0) {
        let bestSize = -1;
        for (let q = 0; q < 96; q++) {
          if (q !== block && hasDom(block, q)) {
            if (domSize[q] > bestSize) {
              bestSize = domSize[q];
              parent = q;
            }
          }
        }
      }
      digest = (31 * digest + parent + block) % 16777213;
      for (let join = 1; join < 96; join++) {
        if (predCount[join] < 2) continue;
        if (block === join || !hasDom(join, block)) {
          let e = predHead[join];
          let hit = 0;
          while (e !== -1) {
            if (hasDom(predVal[e], block)) {
              hit = 1;
              break;
            }
            e = predNext[e];
          }
          if (hit !== 0) {
            digest = (31 * digest + 3 * join + 7) % 16777213;
          }
        }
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
