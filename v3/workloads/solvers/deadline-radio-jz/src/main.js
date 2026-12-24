const MOD = 16777213;
const heapDeadline = new Int32Array(512);
const heapJob = new Int32Array(512);
const heapSlices = new Int32Array(512);

function __workloadChecksum() {
  let heapSize = 0;
  let jobs = 0;
  let sent = 0;
  let expired = 0;
  let digest = 17;

  for (let tick = 0; tick < 980; tick++) {
    if (tick < 900 && tick % 7 < 2) {
      const lanes = tick % 47 < 4 ? 2 : 1;
      for (let lane = 0; lane < lanes; lane++) {
        const dl = tick + 5 + ((tick * 17 + lane * 11) % 46);
        const jb = jobs;
        const sl = 1 + ((tick * 13 + lane * 3) % 7);
        jobs++;

        let i = heapSize++;
        while (i > 0) {
          const p = (i - 1) >> 1;
          if (heapDeadline[p] < dl || (heapDeadline[p] === dl && heapJob[p] < jb)) {
            break;
          }
          heapDeadline[i] = heapDeadline[p];
          heapJob[i] = heapJob[p];
          heapSlices[i] = heapSlices[p];
          i = p;
        }
        heapDeadline[i] = dl;
        heapJob[i] = jb;
        heapSlices[i] = sl;
      }
    }

    while (heapSize > 0 && heapDeadline[0] < tick) {
      heapSize--;
      const dl = heapDeadline[heapSize];
      const jb = heapJob[heapSize];
      const sl = heapSlices[heapSize];
      if (heapSize > 0) {
        let i = 0;
        while (true) {
          let c = (i << 1) + 1;
          if (c >= heapSize) break;
          const r = c + 1;
          if (
            r < heapSize &&
            (heapDeadline[r] < heapDeadline[c] ||
              (heapDeadline[r] === heapDeadline[c] && heapJob[r] < heapJob[c]))
          ) {
            c = r;
          }
          if (dl < heapDeadline[c] || (dl === heapDeadline[c] && jb < heapJob[c])) {
            break;
          }
          heapDeadline[i] = heapDeadline[c];
          heapJob[i] = heapJob[c];
          heapSlices[i] = heapSlices[c];
          i = c;
        }
        heapDeadline[i] = dl;
        heapJob[i] = jb;
        heapSlices[i] = sl;
      }
      expired++;
    }

    if (heapSize > 0) {
      const topSl = heapSlices[0];
      if (topSl === 1) {
        const topJob = heapJob[0];
        heapSize--;
        const dl = heapDeadline[heapSize];
        const jb = heapJob[heapSize];
        const sl = heapSlices[heapSize];
        if (heapSize > 0) {
          let i = 0;
          while (true) {
            let c = (i << 1) + 1;
            if (c >= heapSize) break;
            const r = c + 1;
            if (
              r < heapSize &&
              (heapDeadline[r] < heapDeadline[c] ||
                (heapDeadline[r] === heapDeadline[c] && heapJob[r] < heapJob[c]))
            ) {
              c = r;
            }
            if (dl < heapDeadline[c] || (dl === heapDeadline[c] && jb < heapJob[c])) {
              break;
            }
            heapDeadline[i] = heapDeadline[c];
            heapJob[i] = heapJob[c];
            heapSlices[i] = heapSlices[c];
            i = c;
          }
          heapDeadline[i] = dl;
          heapJob[i] = jb;
          heapSlices[i] = sl;
        }
        sent++;
        digest = (digest * 31 + topJob * 13 + tick) % MOD;
      } else {
        heapSlices[0] = topSl - 1;
      }
    }
  }

  digest = (digest * 31 + 17 * sent + 43 * expired) % MOD;
  return digest >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
