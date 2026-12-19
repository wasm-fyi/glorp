import { arenaAllocF32, arenaAllocI32, Rng } from "./arena";
import { SymGraphCSR } from "./perplexity";
import { Quadtree2D } from "./quadtree";

export class TsneResult {
  yX: usize;
  yY: usize;
  klDiv: f32;
  knnPurity: f32;

  constructor(yX: usize, yY: usize, klDiv: f32, knnPurity: f32) {
    this.yX = yX;
    this.yY = yY;
    this.klDiv = klDiv;
    this.knnPurity = knnPurity;
  }
}

/**
 * Optimizes 2D Student-t embeddings via Barnes-Hut O(N log N) repulsive forces,
 * sparse attractive forces over P_ij CSR, early exaggeration, momentum, and adaptive gains.
 */
export function runBarnesHutTsne(
  graph: SymGraphCSR,
  trueLabels: usize,
  numIters: i32,
  seed: u64
): TsneResult {
  const n = graph.n;
  const rng = new Rng(seed);

  const yX = arenaAllocF32(n);
  const yY = arenaAllocF32(n);
  const velX = arenaAllocF32(n);
  const velY = arenaAllocF32(n);
  const gainX = arenaAllocF32(n);
  const gainY = arenaAllocF32(n);
  const posFx = arenaAllocF32(n);
  const posFy = arenaAllocF32(n);
  const negFx = arenaAllocF32(n);
  const negFy = arenaAllocF32(n);
  const repBuf = arenaAllocF32(4);

  for (let i: i32 = 0; i < n; i++) {
    store<f32>(yX + <usize>(i << 2), rng.nextGaussian(1.0e-4));
    store<f32>(yY + <usize>(i << 2), rng.nextGaussian(1.0e-4));
    store<f32>(gainX + <usize>(i << 2), 1.0);
    store<f32>(gainY + <usize>(i << 2), 1.0);
  }

  const tree = new Quadtree2D(n * 8);
  const theta2: f32 = 0.25; // theta = 0.5
  const eta: f32 = 90.0;
  const vMinGain = f32x4.splat(0.01);
  const vMaxGain = f32x4.splat(5.0);
  const vZero = f32x4.splat(0.0);
  const vOne = f32x4.splat(1.0);
  const vGainInc = f32x4.splat(0.2);
  const vGainDec = f32x4.splat(0.8);

  for (let iter: i32 = 0; iter < numIters; iter++) {
    const exag: f32 = iter < 25 ? 4.0 : 1.0;
    const momentum: f32 = iter < 25 ? 0.5 : 0.8;

    // 1. Rebuild 2D Barnes-Hut Quadtree
    tree.build(yX, yY, n);

    // 2. Accumulate repulsive forces & partition sum Z via quadtree
    let totalZ: f32 = 0.0;
    for (let i: i32 = 0; i < n; i++) {
      store<f32>(repBuf, 0.0);
      store<f32>(repBuf + 4, 0.0);
      store<f32>(repBuf + 8, 0.0);
      const qx = load<f32>(yX + <usize>(i << 2));
      const qy = load<f32>(yY + <usize>(i << 2));
      tree.accumulateRepulsive(0, i, qx, qy, theta2, repBuf);
      store<f32>(negFx + <usize>(i << 2), load<f32>(repBuf));
      store<f32>(negFy + <usize>(i << 2), load<f32>(repBuf + 4));
      totalZ += load<f32>(repBuf + 8);
    }
    const invZ: f32 = totalZ > 1.0e-12 ? 1.0 / totalZ : 1.0;

    // 3. Accumulate sparse attractive forces over symmetric P_ij CSR
    for (let i: i32 = 0; i < n; i++) {
      const xi = load<f32>(yX + <usize>(i << 2));
      const yi = load<f32>(yY + <usize>(i << 2));
      const start = load<i32>(graph.rowPtr + <usize>(i << 2));
      const end = load<i32>(graph.rowPtr + <usize>((i + 1) << 2));
      let ax: f32 = 0.0;
      let ay: f32 = 0.0;
      for (let e: i32 = start; e < end; e++) {
        const j = load<i32>(graph.colIdx + <usize>(e << 2));
        const pij = load<f32>(graph.pVal + <usize>(e << 2)) * exag;
        const dx = xi - load<f32>(yX + <usize>(j << 2));
        const dy = yi - load<f32>(yY + <usize>(j << 2));
        const q = pij / (1.0 + dx * dx + dy * dy);
        ax += q * dx;
        ay += q * dy;
      }
      store<f32>(posFx + <usize>(i << 2), ax);
      store<f32>(posFy + <usize>(i << 2), ay);
    }

    // 4. Vectorized Jacobs adaptive gain + momentum velocity update using Wasm 3.0 relaxed SIMD
    const vInvZ = f32x4.splat(invZ);
    const vFour = f32x4.splat(4.0);
    const vMom = f32x4.splat(momentum);
    const vNegEta = f32x4.splat(-eta);

    let i: i32 = 0;
    for (; i + 4 <= n; i += 4) {
      const off = <usize>(i << 2);
      // X-axis update
      const gxVec = f32x4.mul(
        vFour,
        f32x4.relaxed_nmadd(v128.load(negFx + off), vInvZ, v128.load(posFx + off))
      );
      const vxOld = v128.load(velX + off);
      const sameSignX = f32x4.ge(f32x4.mul(gxVec, vxOld), vZero);
      const gainXOld = v128.load(gainX + off);
      const gainXInc = f32x4.add(gainXOld, vGainInc);
      const gainXDec = f32x4.mul(gainXOld, vGainDec);
      let gainXNew = i32x4.relaxed_laneselect(gainXDec, gainXInc, sameSignX);
      gainXNew = f32x4.relaxed_min(f32x4.relaxed_max(gainXNew, vMinGain), vMaxGain);
      v128.store(gainX + off, gainXNew);

      const vxNew = f32x4.relaxed_madd(
        vMom,
        vxOld,
        f32x4.mul(vNegEta, f32x4.mul(gainXNew, gxVec))
      );
      v128.store(velX + off, vxNew);
      v128.store(yX + off, f32x4.add(v128.load(yX + off), vxNew));

      // Y-axis update
      const gyVec = f32x4.mul(
        vFour,
        f32x4.relaxed_nmadd(v128.load(negFy + off), vInvZ, v128.load(posFy + off))
      );
      const vyOld = v128.load(velY + off);
      const sameSignY = f32x4.ge(f32x4.mul(gyVec, vyOld), vZero);
      const gainYOld = v128.load(gainY + off);
      const gainYInc = f32x4.add(gainYOld, vGainInc);
      const gainYDec = f32x4.mul(gainYOld, vGainDec);
      let gainYNew = i32x4.relaxed_laneselect(gainYDec, gainYInc, sameSignY);
      gainYNew = f32x4.relaxed_min(f32x4.relaxed_max(gainYNew, vMinGain), vMaxGain);
      v128.store(gainY + off, gainYNew);

      const vyNew = f32x4.relaxed_madd(
        vMom,
        vyOld,
        f32x4.mul(vNegEta, f32x4.mul(gainYNew, gyVec))
      );
      v128.store(velY + off, vyNew);
      v128.store(yY + off, f32x4.add(v128.load(yY + off), vyNew));
    }
    for (; i < n; i++) {
      const off = <usize>(i << 2);
      const gx: f32 = <f32>4.0 * (load<f32>(posFx + off) - invZ * load<f32>(negFx + off));
      const gy: f32 = <f32>4.0 * (load<f32>(posFy + off) - invZ * load<f32>(negFy + off));
      const vxOld = load<f32>(velX + off);
      const vyOld = load<f32>(velY + off);
      let gnx: f32 = load<f32>(gainX + off);
      gnx = (gx * vxOld >= <f32>0.0) ? gnx * <f32>0.8 : gnx + <f32>0.2;
      if (gnx < <f32>0.01) gnx = <f32>0.01;
      if (gnx > <f32>5.0) gnx = <f32>5.0;
      store<f32>(gainX + off, gnx);
      const vxNew: f32 = momentum * vxOld - eta * gnx * gx;
      store<f32>(velX + off, vxNew);
      store<f32>(yX + off, load<f32>(yX + off) + vxNew);

      let gny: f32 = load<f32>(gainY + off);
      gny = (gy * vyOld >= <f32>0.0) ? gny * <f32>0.8 : gny + <f32>0.2;
      if (gny < <f32>0.01) gny = <f32>0.01;
      if (gny > <f32>5.0) gny = <f32>5.0;
      store<f32>(gainY + off, gny);
      const vyNew: f32 = momentum * vyOld - eta * gny * gy;
      store<f32>(velY + off, vyNew);
      store<f32>(yY + off, load<f32>(yY + off) + vyNew);
    }

    // 5. Re-center embedding around origin
    let meanX: f32 = 0.0;
    let meanY: f32 = 0.0;
    for (let k: i32 = 0; k < n; k++) {
      meanX += load<f32>(yX + <usize>(k << 2));
      meanY += load<f32>(yY + <usize>(k << 2));
    }
    meanX /= <f32>n;
    meanY /= <f32>n;
    for (let k: i32 = 0; k < n; k++) {
      const off = <usize>(k << 2);
      store<f32>(yX + off, load<f32>(yX + off) - meanX);
      store<f32>(yY + off, load<f32>(yY + off) - meanY);
    }
  }

  // Compute exact final KL divergence and 1-NN cluster purity in 2D
  tree.build(yX, yY, n);
  let finalZ: f32 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    store<f32>(repBuf + 8, 0.0);
    tree.accumulateRepulsive(
      0,
      i,
      load<f32>(yX + <usize>(i << 2)),
      load<f32>(yY + <usize>(i << 2)),
      theta2,
      repBuf
    );
    finalZ += load<f32>(repBuf + 8);
  }
  if (finalZ < 1.0e-12) finalZ = 1.0e-12;

  let kl: f32 = 0.0;
  let nnCorrect: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    const xi = load<f32>(yX + <usize>(i << 2));
    const yi = load<f32>(yY + <usize>(i << 2));
    const start = load<i32>(graph.rowPtr + <usize>(i << 2));
    const end = load<i32>(graph.rowPtr + <usize>((i + 1) << 2));
    for (let e: i32 = start; e < end; e++) {
      const j = load<i32>(graph.colIdx + <usize>(e << 2));
      const pij = load<f32>(graph.pVal + <usize>(e << 2));
      if (pij > 1.0e-12) {
        const dx = xi - load<f32>(yX + <usize>(j << 2));
        const dy = yi - load<f32>(yY + <usize>(j << 2));
        const qij: f32 = (<f32>1.0 / (<f32>1.0 + dx * dx + dy * dy)) / finalZ;
        if (qij > 1.0e-12) {
          kl += pij * Mathf.log(pij / qij);
        }
      }
    }

    let bestD2: f32 = 1.0e30;
    let bestJ: i32 = -1;
    for (let j: i32 = 0; j < n; j++) {
      if (i == j) continue;
      const dx = xi - load<f32>(yX + <usize>(j << 2));
      const dy = yi - load<f32>(yY + <usize>(j << 2));
      const d2 = dx * dx + dy * dy;
      if (d2 < bestD2) {
        bestD2 = d2;
        bestJ = j;
      }
    }
    if (bestJ >= 0) {
      const li = load<i32>(trueLabels + <usize>(i << 2));
      const lj = load<i32>(trueLabels + <usize>(bestJ << 2));
      if (li == lj) nnCorrect++;
    }
  }

  return new TsneResult(yX, yY, kl, <f32>nnCorrect / <f32>n);
}
