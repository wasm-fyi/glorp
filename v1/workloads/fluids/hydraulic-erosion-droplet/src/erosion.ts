// Lagrangian droplet hydraulic erosion with precomputed radial brush kernel.

import { MAP_SIZE, getHeight, addHeight } from "./terrain";

const EROSION_RADIUS: i32 = 3;
const BRUSH_DIAM: i32 = EROSION_RADIUS * 2 + 1;
const MAX_BRUSH_OFFSETS: i32 = BRUSH_DIAM * BRUSH_DIAM; // 49

// Static brush offset & normalized weight buffers
const BRUSH_DX_PTR: usize = memory.data(49 * 4);
const BRUSH_DY_PTR: usize = memory.data(49 * 4);
const BRUSH_W_PTR: usize = memory.data(49 * 4);
let brushCount: i32 = 0;

// Physics constants (Sebastian Lague / Mei et al. Lagrangian droplet model)
const INERTIA: f32 = 0.05;
const SEDIMENT_CAPACITY_FACTOR: f32 = 4.0;
const MIN_SEDIMENT_CAPACITY: f32 = 0.01;
const ERODE_SPEED: f32 = 0.3;
const DEPOSIT_SPEED: f32 = 0.3;
const EVAPORATE_SPEED: f32 = 0.015;
const GRAVITY: f32 = 4.0;
const MAX_DROPLET_LIFETIME: i32 = 40;
const INITIAL_WATER: f32 = 1.0;
const INITIAL_SPEED: f32 = 1.0;

// Output gradient & height scratch values (avoid heap allocations)
let sampledHeight: f32 = 0.0;
let gradX: f32 = 0.0;
let gradY: f32 = 0.0;

export function initBrushKernel(): void {
  brushCount = 0;
  let weightSum: f32 = 0.0;
  const rFloat: f32 = <f32>EROSION_RADIUS;

  for (let dy: i32 = -EROSION_RADIUS; dy <= EROSION_RADIUS; dy++) {
    for (let dx: i32 = -EROSION_RADIUS; dx <= EROSION_RADIUS; dx++) {
      const distSq: f32 = <f32>(dx * dx + dy * dy);
      if (distSq < rFloat * rFloat) {
        const w: f32 = 1.0 - Mathf.sqrt(distSq) / rFloat;
        const off: usize = <usize>brushCount << 2;
        store<i32>(BRUSH_DX_PTR + off, dx);
        store<i32>(BRUSH_DY_PTR + off, dy);
        store<f32>(BRUSH_W_PTR + off, w);
        weightSum += w;
        brushCount++;
      }
    }
  }

  const invSum: f32 = 1.0 / Mathf.max(weightSum, 1e-6);
  for (let i: i32 = 0; i < brushCount; i++) {
    const off: usize = <usize>i << 2;
    store<f32>(BRUSH_W_PTR + off, load<f32>(BRUSH_W_PTR + off) * invSum);
  }
}

function sampleHeightAndGradient(posX: f32, posY: f32): void {
  const coordX: i32 = <i32>posX;
  const coordY: i32 = <i32>posY;
  const x: f32 = posX - <f32>coordX;
  const y: f32 = posY - <f32>coordY;

  const idx00: i32 = coordY * MAP_SIZE + coordX;
  const hNW: f32 = getHeight(idx00);
  const hNE: f32 = getHeight(idx00 + 1);
  const hSW: f32 = getHeight(idx00 + MAP_SIZE);
  const hSE: f32 = getHeight(idx00 + MAP_SIZE + 1);

  gradX = (hNE - hNW) * (1.0 - y) + (hSE - hSW) * y;
  gradY = (hSW - hNW) * (1.0 - x) + (hSE - hNE) * x;
  sampledHeight =
    hNW * (1.0 - x) * (1.0 - y) +
    hNE * x * (1.0 - y) +
    hSW * (1.0 - x) * y +
    hSE * x * y;
}

function xorshift32(state: u32): u32 {
  state ^= state << 13;
  state ^= state >> 17;
  state ^= state << 5;
  return state;
}

export function runErosion(numDroplets: i32): u32 {
  let rng: u32 = 0x5f3759df;
  let erodedSteps: u32 = 0;
  const maxCoord: f32 = <f32>(MAP_SIZE - 2);

  for (let d: i32 = 0; d < numDroplets; d++) {
    rng = xorshift32(rng);
    const ix: i32 = 1 + <i32>((rng >> 16) % <u32>(MAP_SIZE - 3));
    let posX: f32 = <f32>ix + 0.25;
    rng = xorshift32(rng);
    const iy: i32 = 1 + <i32>((rng >> 16) % <u32>(MAP_SIZE - 3));
    let posY: f32 = <f32>iy + 0.25;

    let dirX: f32 = 0.0;
    let dirY: f32 = 0.0;
    let speed: f32 = INITIAL_SPEED;
    let water: f32 = INITIAL_WATER;
    let sediment: f32 = 0.0;

    for (let step: i32 = 0; step < MAX_DROPLET_LIFETIME; step++) {
      const nodeX: i32 = <i32>posX;
      const nodeY: i32 = <i32>posY;
      const cellOffsetX: f32 = posX - <f32>nodeX;
      const cellOffsetY: f32 = posY - <f32>nodeY;
      const dropletIndex: i32 = nodeY * MAP_SIZE + nodeX;

      sampleHeightAndGradient(posX, posY);
      const oldHeight: f32 = sampledHeight;

      dirX = dirX * INERTIA - gradX * (1.0 - INERTIA);
      dirY = dirY * INERTIA - gradY * (1.0 - INERTIA);

      const lenSq: f32 = dirX * dirX + dirY * dirY;
      if (lenSq > 1e-12) {
        const invLen: f32 = 1.0 / Mathf.sqrt(lenSq);
        dirX *= invLen;
        dirY *= invLen;
      } else {
        rng = xorshift32(rng);
        const angle: f32 = <f32>(rng & 0xffff) * (6.283185307 / 65536.0);
        dirX = Mathf.cos(angle);
        dirY = Mathf.sin(angle);
      }

      posX += dirX;
      posY += dirY;

      if (posX < 1.0 || posX >= maxCoord || posY < 1.0 || posY >= maxCoord) {
        break;
      }

      sampleHeightAndGradient(posX, posY);
      const newHeight: f32 = sampledHeight;
      const deltaHeight: f32 = newHeight - oldHeight;

      const slopeTerm: f32 = Mathf.max(-deltaHeight, MIN_SEDIMENT_CAPACITY);
      const capacity: f32 = slopeTerm * speed * water * SEDIMENT_CAPACITY_FACTOR;

      if (sediment > capacity || deltaHeight > 0.0) {
        const rawDeposit: f32 =
          deltaHeight > 0.0
            ? Mathf.min(deltaHeight, sediment)
            : (sediment - capacity) * DEPOSIT_SPEED;
        const amountToDeposit: f32 = Mathf.max(0.0, rawDeposit);
        sediment -= amountToDeposit;

        addHeight(dropletIndex, amountToDeposit * (1.0 - cellOffsetX) * (1.0 - cellOffsetY));
        addHeight(dropletIndex + 1, amountToDeposit * cellOffsetX * (1.0 - cellOffsetY));
        addHeight(dropletIndex + MAP_SIZE, amountToDeposit * (1.0 - cellOffsetX) * cellOffsetY);
        addHeight(dropletIndex + MAP_SIZE + 1, amountToDeposit * cellOffsetX * cellOffsetY);
      } else {
        const erodeCap: f32 = (capacity - sediment) * ERODE_SPEED;
        const amountToErode: f32 = Mathf.max(0.0, Mathf.min(erodeCap, -deltaHeight));

        for (let b: i32 = 0; b < brushCount; b++) {
          const off: usize = <usize>b << 2;
          const bx: i32 = nodeX + load<i32>(BRUSH_DX_PTR + off);
          const by: i32 = nodeY + load<i32>(BRUSH_DY_PTR + off);
          if (bx >= 0 && bx < MAP_SIZE && by >= 0 && by < MAP_SIZE) {
            const idx: i32 = by * MAP_SIZE + bx;
            const w: f32 = load<f32>(BRUSH_W_PTR + off);
            const deltaErode: f32 = amountToErode * w;
            const curH: f32 = getHeight(idx);
            const clamped: f32 = deltaErode > curH ? curH : deltaErode;
            addHeight(idx, -clamped);
            sediment += clamped;
          }
        }
        erodedSteps++;
      }

      const nextSpeedSq: f32 = speed * speed + (-deltaHeight) * GRAVITY;
      speed = nextSpeedSq > 0.0 ? Mathf.sqrt(nextSpeedSq) : 0.0;
      water *= 1.0 - EVAPORATE_SPEED;
    }
  }

  return erodedSteps;
}
