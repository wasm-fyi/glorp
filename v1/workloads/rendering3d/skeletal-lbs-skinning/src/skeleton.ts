import {
  mat3NormalFromMat4,
  mat4FromTRS,
  mat4Invert,
  mat4Mul,
  setQuatFromEulerXYZ,
  slerpQuat,
} from "./math3d";

export const NUM_JOINTS: i32 = 24;

export const jointParent = new StaticArray<i32>(NUM_JOINTS);
export const bindLocalT = new StaticArray<f32>(NUM_JOINTS * 3);
export const bindGlobalMat = new StaticArray<f32>(NUM_JOINTS * 16);
export const invBindMat = new StaticArray<f32>(NUM_JOINTS * 16);

export const poseLocalMat = new StaticArray<f32>(NUM_JOINTS * 16);
export const poseGlobalMat = new StaticArray<f32>(NUM_JOINTS * 16);
export const skinMat = new StaticArray<f32>(NUM_JOINTS * 16);
export const normMat = new StaticArray<f32>(NUM_JOINTS * 9);

const keyQuatA = new StaticArray<f32>(4);
const keyQuatB = new StaticArray<f32>(4);
const interpQuat = new StaticArray<f32>(4);

function setJoint(idx: i32, parent: i32, tx: f32, ty: f32, tz: f32): void {
  unchecked(jointParent[idx] = parent);
  unchecked(bindLocalT[idx * 3 + 0] = tx);
  unchecked(bindLocalT[idx * 3 + 1] = ty);
  unchecked(bindLocalT[idx * 3 + 2] = tz);
}

export function initSkeleton(): void {
  setJoint(0, -1, 0.0, 0.95, 0.0);    // Pelvis
  setJoint(1, 0, 0.0, 0.16, 0.0);     // SpineLower
  setJoint(2, 1, 0.0, 0.18, 0.0);     // SpineMid
  setJoint(3, 2, 0.0, 0.20, 0.0);     // Chest
  setJoint(4, 3, 0.0, 0.16, 0.0);     // Neck
  setJoint(5, 4, 0.0, 0.14, 0.0);     // Head

  setJoint(6, 3, -0.14, 0.12, 0.0);   // ClavicleL
  setJoint(7, 6, -0.14, -0.02, 0.0);  // UpperArmL
  setJoint(8, 7, -0.26, 0.0, 0.0);    // ForearmL
  setJoint(9, 8, -0.24, 0.0, 0.0);    // HandL

  setJoint(10, 3, 0.14, 0.12, 0.0);   // ClavicleR
  setJoint(11, 10, 0.14, -0.02, 0.0); // UpperArmR
  setJoint(12, 11, 0.26, 0.0, 0.0);   // ForearmR
  setJoint(13, 12, 0.24, 0.0, 0.0);   // HandR

  setJoint(14, 0, -0.11, -0.06, 0.0); // HipL
  setJoint(15, 14, 0.0, -0.05, 0.0);  // ThighL
  setJoint(16, 15, 0.0, -0.40, 0.0);  // ShinL
  setJoint(17, 16, 0.0, -0.38, 0.0);  // FootL
  setJoint(18, 17, 0.0, -0.04, 0.12); // ToeL

  setJoint(19, 0, 0.11, -0.06, 0.0);  // HipR
  setJoint(20, 19, 0.0, -0.05, 0.0);  // ThighR
  setJoint(21, 20, 0.0, -0.40, 0.0);  // ShinR
  setJoint(22, 21, 0.0, -0.38, 0.0);  // FootR
  setJoint(23, 22, 0.0, -0.04, 0.12); // ToeR

  // Compute global bind pose and inverse bind matrices
  for (let j: i32 = 0; j < NUM_JOINTS; j++) {
    const tx = unchecked(bindLocalT[j * 3 + 0]);
    const ty = unchecked(bindLocalT[j * 3 + 1]);
    const tz = unchecked(bindLocalT[j * 3 + 2]);
    mat4FromTRS(poseLocalMat, j * 16, tx, ty, tz, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0);
    const p = unchecked(jointParent[j]);
    if (p < 0) {
      for (let k: i32 = 0; k < 16; k++) {
        unchecked(bindGlobalMat[j * 16 + k] = poseLocalMat[j * 16 + k]);
      }
    } else {
      mat4Mul(bindGlobalMat, j * 16, bindGlobalMat, p * 16, poseLocalMat, j * 16);
    }
    mat4Invert(invBindMat, j * 16, bindGlobalMat, j * 16);
  }
}

// Evaluate forward kinematics & skinning palette at animation time t (0 = exact bind pose)
export function evalSkeletonPose(phase: f32, activeAnim: bool): void {
  const s = activeAnim ? Mathf.sin(phase) : 0.0;
  const c = activeAnim ? Mathf.cos(phase) : 0.0;
  const blend: f32 = activeAnim ? <f32>(0.5 + 0.5 * Mathf.sin(phase * 0.5)) : 0.0;

  for (let j: i32 = 0; j < NUM_JOINTS; j++) {
    let tx = unchecked(bindLocalT[j * 3 + 0]);
    let ty = unchecked(bindLocalT[j * 3 + 1]);
    let tz = unchecked(bindLocalT[j * 3 + 2]);
    let sx: f32 = 1.0;
    let sy: f32 = 1.0;
    let sz: f32 = 1.0;

    let rxA: f32 = 0.0;
    let ryA: f32 = 0.0;
    let rzA: f32 = 0.0;
    let rxB: f32 = 0.0;
    let ryB: f32 = 0.0;
    let rzB: f32 = 0.0;

    if (activeAnim) {
      if (j == 0) {
        ty += 0.06 * Mathf.abs(s);
        ryA = 0.14 * s;
        ryB = -0.14 * s;
      } else if (j == 1 || j == 2 || j == 3) {
        rxA = 0.08 * c;
        ryA = 0.12 * s;
        rxB = -0.05 * s;
        ryB = -0.10 * c;
        // Squash-and-stretch breathing scale exercises normal inverse-transpose
        sy = 1.0 + 0.05 * s;
        sx = 1.0 - 0.025 * s;
        sz = 1.0 - 0.025 * s;
      } else if (j == 7 || j == 11) {
        const sign: f32 = j == 7 ? 1.0 : -1.0;
        rxA = 0.65 * s * sign;
        rzA = 0.25 * sign;
        rxB = -0.55 * c * sign;
        rzB = 0.15 * sign;
      } else if (j == 8 || j == 12) {
        const sign: f32 = j == 8 ? 1.0 : -1.0;
        ryA = 0.55 * (0.5 + 0.5 * c) * sign;
        ryB = 0.85 * (0.5 - 0.5 * s) * sign;
      } else if (j == 15 || j == 20) {
        const sign: f32 = j == 15 ? 1.0 : -1.0;
        rxA = -0.68 * s * sign;
        rxB = 0.58 * c * sign;
      } else if (j == 16 || j == 21) {
        const sign: f32 = j == 16 ? 1.0 : -1.0;
        rxA = 0.72 * Mathf.max(0.0, s * sign);
        rxB = 0.62 * Mathf.max(0.0, -c * sign);
      } else if (j == 4 || j == 5) {
        rxA = -0.10 * c;
        ryA = -0.15 * s;
        rxB = 0.12 * s;
      }
    }

    setQuatFromEulerXYZ(rxA, ryA, rzA, keyQuatA, 0);
    setQuatFromEulerXYZ(rxB, ryB, rzB, keyQuatB, 0);
    slerpQuat(keyQuatA, 0, keyQuatB, 0, blend, interpQuat, 0);

    mat4FromTRS(
      poseLocalMat,
      j * 16,
      tx,
      ty,
      tz,
      unchecked(interpQuat[0]),
      unchecked(interpQuat[1]),
      unchecked(interpQuat[2]),
      unchecked(interpQuat[3]),
      sx,
      sy,
      sz
    );

    const p = unchecked(jointParent[j]);
    if (p < 0) {
      for (let k: i32 = 0; k < 16; k++) {
        unchecked(poseGlobalMat[j * 16 + k] = poseLocalMat[j * 16 + k]);
      }
    } else {
      mat4Mul(poseGlobalMat, j * 16, poseGlobalMat, p * 16, poseLocalMat, j * 16);
    }

    // Skinning matrix = globalPose[j] * invBind[j]
    mat4Mul(skinMat, j * 16, poseGlobalMat, j * 16, invBindMat, j * 16);
    // 3x3 inverse-transpose normal transform matrix
    mat3NormalFromMat4(normMat, j * 9, skinMat, j * 16);
  }
}
