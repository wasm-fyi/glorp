import {
  addLoad,
  addMember,
  addNode,
  fixDof,
  fixNodeAll,
  resetProblem,
} from "./truss";

const STEEL_E: f64 = 2.1e11; // 210 GPa structural steel

/**
 * Golden equilateral 3D tripod truss with exact symmetric closed-form axial forces.
 */
export function buildGoldenTripodScene(): void {
  resetProblem();
  const s3 = Math.sqrt(3.0);
  const n0 = addNode(0.0, 0.0, 0.0);
  const n1 = addNode(2.0, 0.0, 0.0);
  const n2 = addNode(1.0, s3, 0.0);
  const n3 = addNode(1.0, s3 / 3.0, 2.0);

  fixNodeAll(n0);
  fixNodeAll(n1);
  fixNodeAll(n2);

  const area: f64 = 0.0025; // 25 cm^2
  addMember(n0, n3, area, STEEL_E);
  addMember(n1, n3, area, STEEL_E);
  addMember(n2, n3, area, STEEL_E);

  addLoad(n3, 0.0, 0.0, -30000.0);
}

/**
 * 10-bay 3D Pratt/Warren Highway Bridge Truss (40 nodes, 120 DOFs, 134 members).
 * Ordered bay-by-bay along X so half-bandwidth remains compact (<= 17).
 */
export function buildBridgeTrussScene(liveLoadScale: f64, windLoad: f64): void {
  resetProblem();

  const bays: i32 = 10;
  const bayLen: f64 = 4.5;
  const deckW: f64 = 5.0;
  const height: f64 = 4.2;

  const chordA: f64 = 0.0085;
  const diagA: f64 = 0.0055;
  const braceA: f64 = 0.0032;

  // Store node indices per bay: bottom-left, bottom-right, top-left, top-right
  const bl = new StaticArray<i32>(11);
  const br = new StaticArray<i32>(11);
  const tl = new StaticArray<i32>(11);
  const tr = new StaticArray<i32>(11);

  for (let i: i32 = 0; i <= bays; i++) {
    const x = <f64>i * bayLen;
    unchecked((bl[i] = addNode(x, 0.0, 0.0)));
    unchecked((br[i] = addNode(x, deckW, 0.0)));
    if (i > 0 && i < bays) {
      unchecked((tl[i] = addNode(x, 0.0, height)));
      unchecked((tr[i] = addNode(x, deckW, height)));
    } else {
      unchecked((tl[i] = -1));
      unchecked((tr[i] = -1));
    }
  }

  // Pinned supports at left abutment (x=0), roller supports at right abutment (x=45m)
  fixNodeAll(unchecked(bl[0]));
  fixNodeAll(unchecked(br[0]));
  fixDof(unchecked(bl[bays]), 1); // lateral Y fixed
  fixDof(unchecked(bl[bays]), 2); // vertical Z fixed
  fixDof(unchecked(br[bays]), 1);
  fixDof(unchecked(br[bays]), 2);

  // Bottom deck transverse floor beams + X-bracing + longitudinal chords
  for (let i: i32 = 0; i <= bays; i++) {
    addMember(unchecked(bl[i]), unchecked(br[i]), chordA, STEEL_E);
    if (i < bays) {
      addMember(unchecked(bl[i]), unchecked(bl[i + 1]), chordA, STEEL_E);
      addMember(unchecked(br[i]), unchecked(br[i + 1]), chordA, STEEL_E);
      addMember(unchecked(bl[i]), unchecked(br[i + 1]), braceA, STEEL_E);
      addMember(unchecked(br[i]), unchecked(bl[i + 1]), braceA, STEEL_E);
    }
  }

  // End inclined portal struts and verticals + side diagonals
  addMember(unchecked(bl[0]), unchecked(tl[1]), chordA, STEEL_E);
  addMember(unchecked(br[0]), unchecked(tr[1]), chordA, STEEL_E);
  addMember(unchecked(bl[0]), unchecked(tr[1]), braceA, STEEL_E);
  addMember(unchecked(br[0]), unchecked(tl[1]), braceA, STEEL_E);

  addMember(unchecked(bl[bays]), unchecked(tl[bays - 1]), chordA, STEEL_E);
  addMember(unchecked(br[bays]), unchecked(tr[bays - 1]), chordA, STEEL_E);
  addMember(unchecked(bl[bays]), unchecked(tr[bays - 1]), braceA, STEEL_E);
  addMember(unchecked(br[bays]), unchecked(tl[bays - 1]), braceA, STEEL_E);

  for (let i: i32 = 1; i < bays; i++) {
    // Vertical posts & top transverse portal struts
    addMember(unchecked(bl[i]), unchecked(tl[i]), diagA, STEEL_E);
    addMember(unchecked(br[i]), unchecked(tr[i]), diagA, STEEL_E);
    addMember(unchecked(tl[i]), unchecked(tr[i]), braceA, STEEL_E);

    if (i < bays - 1) {
      // Top longitudinal chords & upper lateral K/X bracing
      addMember(unchecked(tl[i]), unchecked(tl[i + 1]), chordA, STEEL_E);
      addMember(unchecked(tr[i]), unchecked(tr[i + 1]), chordA, STEEL_E);
      addMember(unchecked(tl[i]), unchecked(tr[i + 1]), braceA, STEEL_E);

      // Symmetric Pratt diagonals sloping toward center
      if (i < bays / 2) {
        addMember(unchecked(tl[i]), unchecked(bl[i + 1]), diagA, STEEL_E);
        addMember(unchecked(tr[i]), unchecked(br[i + 1]), diagA, STEEL_E);
      } else {
        addMember(unchecked(bl[i]), unchecked(tl[i + 1]), diagA, STEEL_E);
        addMember(unchecked(br[i]), unchecked(tr[i + 1]), diagA, STEEL_E);
      }
    }
  }

  // Gravity dead load + asymmetric truck axle load + lateral wind
  for (let i: i32 = 1; i < bays; i++) {
    const truckFactor = i == 3 || i == 4 ? 2.4 * liveLoadScale : 1.0 * liveLoadScale;
    addLoad(unchecked(bl[i]), 0.0, 0.0, -48000.0 * truckFactor);
    addLoad(unchecked(br[i]), 0.0, 0.0, -34000.0 * truckFactor);
    addLoad(unchecked(tl[i]), 0.0, windLoad, -12000.0);
    addLoad(unchecked(tr[i]), 0.0, windLoad * 0.4, -12000.0);
  }
}

/**
 * 12-Bay 3D Triangular Tower Crane Boom (39 nodes, 117 DOFs, 117 members).
 * Cantilevered triangular space truss from tower mast with tip hoist load & slewing torque.
 */
export function buildCraneJibScene(tipLoadN: f64, slewSideN: f64): void {
  resetProblem();

  const bays: i32 = 12;
  const bayLen: f64 = 2.8;
  const baseHalfW: f64 = 0.95;
  const apexZ: f64 = 1.65;

  const chordA: f64 = 0.0042;
  const laceA: f64 = 0.0021;

  const bl = new StaticArray<i32>(13);
  const br = new StaticArray<i32>(13);
  const top = new StaticArray<i32>(13);

  for (let i: i32 = 0; i <= bays; i++) {
    const x = <f64>i * bayLen;
    // Slight taper toward tip
    const taper = 1.0 - (<f64>i / <f64>bays) * 0.35;
    const hw = baseHalfW * taper;
    const hz = apexZ * taper;
    unchecked((bl[i] = addNode(x, -hw, 0.0)));
    unchecked((br[i] = addNode(x, hw, 0.0)));
    unchecked((top[i] = addNode(x, 0.0, hz)));
  }

  // Root triangle clamped to tower slewing ring
  fixNodeAll(unchecked(bl[0]));
  fixNodeAll(unchecked(br[0]));
  fixNodeAll(unchecked(top[0]));

  for (let i: i32 = 0; i <= bays; i++) {
    addMember(unchecked(bl[i]), unchecked(br[i]), laceA, STEEL_E);
    addMember(unchecked(bl[i]), unchecked(top[i]), laceA, STEEL_E);
    addMember(unchecked(br[i]), unchecked(top[i]), laceA, STEEL_E);

    if (i < bays) {
      addMember(unchecked(bl[i]), unchecked(bl[i + 1]), chordA, STEEL_E);
      addMember(unchecked(br[i]), unchecked(br[i + 1]), chordA, STEEL_E);
      addMember(unchecked(top[i]), unchecked(top[i + 1]), chordA, STEEL_E);

      // Alternating Warren lacing on all 3 faces
      if ((i & 1) == 0) {
        addMember(unchecked(bl[i]), unchecked(br[i + 1]), laceA, STEEL_E);
        addMember(unchecked(bl[i]), unchecked(top[i + 1]), laceA, STEEL_E);
        addMember(unchecked(br[i]), unchecked(top[i + 1]), laceA, STEEL_E);
      } else {
        addMember(unchecked(br[i]), unchecked(bl[i + 1]), laceA, STEEL_E);
        addMember(unchecked(top[i]), unchecked(bl[i + 1]), laceA, STEEL_E);
        addMember(unchecked(top[i]), unchecked(br[i + 1]), laceA, STEEL_E);
      }
    }
  }

  // Self-weight along jib + trolley hoist load at bays 9 and 12 + slewing lateral load
  for (let i: i32 = 1; i <= bays; i++) {
    addLoad(unchecked(bl[i]), 0.0, slewSideN * 0.08, -2200.0);
    addLoad(unchecked(br[i]), 0.0, slewSideN * 0.08, -2200.0);
    addLoad(unchecked(top[i]), 0.0, slewSideN * 0.04, -1400.0);
  }
  addLoad(unchecked(bl[bays]), 0.0, slewSideN, -tipLoadN * 0.5);
  addLoad(unchecked(br[bays]), 0.0, slewSideN, -tipLoadN * 0.5);
  addLoad(unchecked(bl[9]), 0.0, 0.0, -tipLoadN * 0.25);
  addLoad(unchecked(br[9]), 0.0, 0.0, -tipLoadN * 0.25);
}
