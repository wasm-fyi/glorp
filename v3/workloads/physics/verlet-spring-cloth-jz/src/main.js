// 2D Verlet integration of a 20x20 mass-spring cloth with Jakobsen constraint relaxation & collision.
const GRID = 20;
const N_NODES = GRID * GRID;
const MAX_CONSTRAINTS = N_NODES * 3;
const N_STEPS = 48;
const RELAX_ITERS = 4;

const posX = new Float64Array(N_NODES);
const posY = new Float64Array(N_NODES);
const oldX = new Float64Array(N_NODES);
const oldY = new Float64Array(N_NODES);
const pinned = new Uint8Array(N_NODES);

const cA = new Int32Array(MAX_CONSTRAINTS);
const cB = new Int32Array(MAX_CONSTRAINTS);
const cRest = new Float64Array(MAX_CONSTRAINTS);

function __workloadChecksum() {
  const spacing = 1.0;
  for (let y = 0; y < GRID; y++) {
    for (let x = 0; x < GRID; x++) {
      const idx = y * GRID + x;
      posX[idx] = x * spacing;
      posY[idx] = y * spacing;
      oldX[idx] = x * spacing;
      oldY[idx] = y * spacing;
      pinned[idx] = (y === 0 && (x === 0 || x === 6 || x === 13 || x === GRID - 1)) ? 1 : 0;
    }
  }

  let nCons = 0;
  const diagRest = spacing * Math.sqrt(2.0);
  for (let y = 0; y < GRID; y++) {
    for (let x = 0; x < GRID; x++) {
      const idx = y * GRID + x;
      if (x + 1 < GRID) {
        cA[nCons] = idx;
        cB[nCons] = idx + 1;
        cRest[nCons] = spacing;
        nCons++;
      }
      if (y + 1 < GRID) {
        cA[nCons] = idx;
        cB[nCons] = idx + GRID;
        cRest[nCons] = spacing;
        nCons++;
      }
      if (x + 1 < GRID && y + 1 < GRID) {
        cA[nCons] = idx;
        cB[nCons] = idx + GRID + 1;
        cRest[nCons] = diagRest;
        nCons++;
      }
    }
  }

  const dt = 0.04;
  const gravity = 9.81 * dt * dt;
  const damping = 0.992;
  const obsX = 9.5;
  const obsY = 12.0;
  const obsR = 4.2;
  const obsR2 = obsR * obsR;

  for (let step = 0; step < N_STEPS; step++) {
    const wind = 1.4 * Math.sin(step * 0.22) * dt * dt;

    // Verlet position update
    for (let i = 0; i < N_NODES; i++) {
      if (pinned[i]) continue;
      const vx = (posX[i] - oldX[i]) * damping;
      const vy = (posY[i] - oldY[i]) * damping;
      oldX[i] = posX[i];
      oldY[i] = posY[i];
      posX[i] = posX[i] + vx + wind;
      posY[i] = posY[i] + vy + gravity;
    }

    // Iterative distance-constraint relaxation + circular obstacle collision
    for (let iter = 0; iter < RELAX_ITERS; iter++) {
      for (let c = 0; c < nCons; c++) {
        const a = cA[c];
        const b = cB[c];
        const dx = posX[b] - posX[a];
        const dy = posY[b] - posY[a];
        const dist = Math.sqrt(dx * dx + dy * dy) + 1e-12;
        const diff = (dist - cRest[c]) / dist;
        const pa = pinned[a];
        const pb = pinned[b];
        if (!pa && !pb) {
          const hx = dx * 0.5 * diff;
          const hy = dy * 0.5 * diff;
          posX[a] += hx;
          posY[a] += hy;
          posX[b] -= hx;
          posY[b] -= hy;
        } else if (!pa) {
          posX[a] += dx * diff;
          posY[a] += dy * diff;
        } else if (!pb) {
          posX[b] -= dx * diff;
          posY[b] -= dy * diff;
        }
      }

      for (let i = 0; i < N_NODES; i++) {
        if (pinned[i]) continue;
        const dx = posX[i] - obsX;
        const dy = posY[i] - obsY;
        const d2 = dx * dx + dy * dy;
        if (d2 < obsR2 && d2 > 1e-12) {
          const d = Math.sqrt(d2);
          const scale = obsR / d;
          posX[i] = obsX + dx * scale;
          posY[i] = obsY + dy * scale;
        }
      }
    }
  }

  let hash = 2166136261 >>> 0;
  for (let i = 0; i < N_NODES; i += 4) {
    const qx = Math.floor((posX[i] + 50.0) * 1000.0) | 0;
    const qy = Math.floor((posY[i] + 50.0) * 1000.0) | 0;
    hash = Math.imul(hash ^ (qx & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ (qy & 0xffff), 16777619) >>> 0;
  }
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
