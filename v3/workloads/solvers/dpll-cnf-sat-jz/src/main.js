// Iterative DPLL 3-SAT solver with unit propagation and trail backtracking over synthetic 3-CNF.
const N_VARS = 24;
const N_CLAUSES = 96;
const N_INSTANCES = 16;

// Clauses stored as 3 signed literals in [-(N_VARS)..-1, 1..N_VARS]
const clLit0 = new Int32Array(N_CLAUSES);
const clLit1 = new Int32Array(N_CLAUSES);
const clLit2 = new Int32Array(N_CLAUSES);

// Assignment: 0 = unassigned, 1 = true, -1 = false
const assign = new Int32Array(N_VARS + 1);
const trailVar = new Int32Array(N_VARS + 2);
const trailMark = new Int32Array(N_VARS + 2);
const decVar = new Int32Array(N_VARS + 2);
const decPhase = new Int32Array(N_VARS + 2);

function litVal(lit) {
  const v = lit > 0 ? lit : -lit;
  const a = assign[v];
  if (a === 0) return 0;
  return lit > 0 ? a : -a;
}

function generateInstance(seed, plantedSat) {
  let rng = seed >>> 0;
  // Optional planted assignment so half the instances are guaranteed SAT and half are hard random
  for (let v = 1; v <= N_VARS; v++) {
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    assign[v] = ((rng >>> 31) & 1) ? 1 : -1;
  }

  for (let c = 0; c < N_CLAUSES; c++) {
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const v0 = 1 + ((rng >>> 24) % N_VARS);
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    let v1 = 1 + ((rng >>> 24) % N_VARS);
    if (v1 === v0) v1 = (v0 % N_VARS) + 1;
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    let v2 = 1 + ((rng >>> 24) % N_VARS);
    if (v2 === v0 || v2 === v1) v2 = ((v1) % N_VARS) + 1;

    let l0 = ((rng >>> 16) & 1) ? v0 : -v0;
    let l1 = ((rng >>> 17) & 1) ? v1 : -v1;
    let l2 = ((rng >>> 18) & 1) ? v2 : -v2;

    if (plantedSat && litVal(l0) < 0 && litVal(l1) < 0 && litVal(l2) < 0) {
      l0 = -l0;
    }
    clLit0[c] = l0;
    clLit1[c] = l1;
    clLit2[c] = l2;
  }
}

function solveDpll() {
  for (let v = 1; v <= N_VARS; v++) assign[v] = 0;
  let trailLen = 0;
  let level = 0;
  let steps = 0;

  while (true) {
    // Unit propagation loop
    let conflict = 0;
    let propagated = 1;
    while (propagated && !conflict) {
      propagated = 0;
      for (let c = 0; c < N_CLAUSES; c++) {
        const a0 = litVal(clLit0[c]);
        if (a0 === 1) continue;
        const a1 = litVal(clLit1[c]);
        if (a1 === 1) continue;
        const a2 = litVal(clLit2[c]);
        if (a2 === 1) continue;

        let unassignedCount = 0;
        let unitLit = 0;
        if (a0 === 0) { unassignedCount++; unitLit = clLit0[c]; }
        if (a1 === 0) { unassignedCount++; unitLit = clLit1[c]; }
        if (a2 === 0) { unassignedCount++; unitLit = clLit2[c]; }

        if (unassignedCount === 0) {
          conflict = 1;
          break;
        }
        if (unassignedCount === 1) {
          const v = unitLit > 0 ? unitLit : -unitLit;
          assign[v] = unitLit > 0 ? 1 : -1;
          trailVar[trailLen++] = v;
          propagated = 1;
          steps++;
        }
      }
    }

    if (conflict) {
      // Backtrack to latest decision that hasn't tried its second branch
      while (level > 0 && decPhase[level - 1] === 1) {
        level--;
        const target = trailMark[level];
        while (trailLen > target) {
          assign[trailVar[--trailLen]] = 0;
        }
      }
      if (level === 0) {
        return (steps << 1) >>> 0; // UNSAT
      }
      // Flip branch at level - 1
      const target = trailMark[level - 1];
      while (trailLen > target) {
        assign[trailVar[--trailLen]] = 0;
      }
      decPhase[level - 1] = 1;
      const v = decVar[level - 1];
      assign[v] = -1;
      trailVar[trailLen++] = v;
      steps++;
    } else {
      // Pick first unassigned variable
      let nextVar = 0;
      for (let v = 1; v <= N_VARS; v++) {
        if (assign[v] === 0) {
          nextVar = v;
          break;
        }
      }
      if (nextVar === 0) {
        // Verify satisfying model and return SAT signature
        let modelBits = 0;
        for (let v = 1; v <= N_VARS; v++) {
          if (assign[v] === 1) modelBits |= (1 << (v - 1));
        }
        return (((steps << 1) | 1) ^ modelBits) >>> 0;
      }
      trailMark[level] = trailLen;
      decVar[level] = nextVar;
      decPhase[level] = 0;
      level++;
      assign[nextVar] = 1;
      trailVar[trailLen++] = nextVar;
      steps++;
    }
  }
}

function __workloadChecksum() {
  let hash = 2166136261 >>> 0;
  for (let inst = 0; inst < N_INSTANCES; inst++) {
    const seed = (0x27d4eb2d + Math.imul(inst + 1, 0x165667b1)) >>> 0;
    generateInstance(seed, (inst & 1) === 0 ? 1 : 0);
    const res = solveDpll();
    hash = Math.imul(hash ^ (res & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ ((res >>> 16) & 0xffff), 16777619) >>> 0;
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
