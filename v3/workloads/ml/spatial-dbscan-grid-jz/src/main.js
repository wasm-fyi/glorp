const MOD = 16777213;
const N = 384;

const px = new Int32Array(N);
const py = new Int32Array(N);
const adj = new Int32Array(N * N);
const deg = new Int32Array(N);
const category = new Int32Array(N);
const queue = new Int32Array(N);

function __workloadChecksum() {
  let digest = 17;
  for (let survey = 0; survey < 42; survey++) {
    const surveyDiv7 = (survey / 7) | 0;
    for (let index = 0; index < N; index++) {
      const center = index % 5;
      const cx = 12 + ((13 * center + 17 * survey + center * survey) % 37);
      const cy = 12 + ((19 * center + 23 * survey + surveyDiv7) % 37);
      if (index % 9 !== 0) {
        px[index] = cx + ((17 * index + 29 * survey + ((index / 19) | 0)) % 17) - 8;
        py[index] = cy + ((23 * index + 61 * survey + ((index / 7) | 0)) % 17) - 8;
      } else {
        px[index] = (37 * index + 19 * survey + ((index / 13) | 0)) % 64;
        py[index] = (61 * index + 13 * survey) % 64;
      }
      category[index] = 0;
    }
    for (let i = 0; i < N; i++) {
      const xi = px[i];
      const yi = py[i];
      const base = i * N;
      let d = 0;
      for (let j = 0; j < N; j++) {
        const dx = xi - px[j];
        const dy = yi - py[j];
        if (dx * dx + dy * dy <= 49) {
          adj[base + d] = j;
          d++;
        }
      }
      deg[i] = d;
    }
    let count = 0;
    for (let seed = 0; seed < N; seed++) {
      if (category[seed] !== 0) continue;
      if (deg[seed] < 5) {
        category[seed] = -1;
        continue;
      }
      count++;
      category[seed] = count;
      let head = 0;
      let tail = 0;
      queue[tail++] = seed;
      while (head < tail) {
        const point = queue[head++];
        const base = point * N;
        const d = deg[point];
        for (let k = 0; k < d; k++) {
          const neighbor = adj[base + k];
          const cat = category[neighbor];
          if (cat > 0) continue;
          if (cat === 0 && deg[neighbor] >= 5) {
            queue[tail++] = neighbor;
          }
          category[neighbor] = count;
        }
      }
    }
    for (let i = 0; i < N; i++) {
      digest = (31 * digest + 17 * (category[i] + 1) + deg[i]) % MOD;
    }
    digest = (31 * digest + count) % MOD;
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
