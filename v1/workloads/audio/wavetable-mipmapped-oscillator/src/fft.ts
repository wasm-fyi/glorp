export const TABLE_SIZE: i32 = 1024;
export const LOG2_N: i32 = 10;

const TWIDDLE_COS_PTR: usize = memory.data(TABLE_SIZE * 4);
const TWIDDLE_SIN_PTR: usize = memory.data(TABLE_SIZE * 4);
const BITREV_PTR: usize = memory.data(TABLE_SIZE * 4);

let tablesInitialized: bool = false;

export function initFftTables(): void {
  if (tablesInitialized) return;
  const twoPiOverN: f32 = <f32>(2.0 * Math.PI) / <f32>TABLE_SIZE;
  for (let i: i32 = 0; i < TABLE_SIZE / 2; i++) {
    const angle: f32 = twoPiOverN * <f32>i;
    store<f32>(TWIDDLE_COS_PTR + (<usize>i << 2), Mathf.cos(angle));
    store<f32>(TWIDDLE_SIN_PTR + (<usize>i << 2), Mathf.sin(angle));
  }
  for (let i: i32 = 0; i < TABLE_SIZE; i++) {
    let x: i32 = i;
    let r: i32 = 0;
    for (let b: i32 = 0; b < LOG2_N; b++) {
      r = (r << 1) | (x & 1);
      x >>= 1;
    }
    store<i32>(BITREV_PTR + (<usize>i << 2), r);
  }
  tablesInitialized = true;
}

export function fft1024(rePtr: usize, imPtr: usize, inverse: bool): void {
  for (let i: i32 = 0; i < TABLE_SIZE; i++) {
    const j: i32 = load<i32>(BITREV_PTR + (<usize>i << 2));
    if (i < j) {
      const iOff: usize = <usize>i << 2;
      const jOff: usize = <usize>j << 2;
      const tr: f32 = load<f32>(rePtr + iOff);
      const ti: f32 = load<f32>(imPtr + iOff);
      store<f32>(rePtr + iOff, load<f32>(rePtr + jOff));
      store<f32>(imPtr + iOff, load<f32>(imPtr + jOff));
      store<f32>(rePtr + jOff, tr);
      store<f32>(imPtr + jOff, ti);
    }
  }

  const sign: f32 = inverse ? 1.0 : -1.0;
  let halfSize: i32 = 1;
  let step: i32 = TABLE_SIZE >> 1;

  for (let stage: i32 = 0; stage < LOG2_N; stage++) {
    const size: i32 = halfSize << 1;
    for (let start: i32 = 0; start < TABLE_SIZE; start += size) {
      let twIdx: i32 = 0;
      for (let k: i32 = 0; k < halfSize; k++) {
        const twOff: usize = <usize>twIdx << 2;
        const wr: f32 = load<f32>(TWIDDLE_COS_PTR + twOff);
        const wi: f32 = sign * load<f32>(TWIDDLE_SIN_PTR + twOff);

        const evenOff: usize = <usize>(start + k) << 2;
        const oddOff: usize = <usize>(start + k + halfSize) << 2;

        const or: f32 = load<f32>(rePtr + oddOff);
        const oi: f32 = load<f32>(imPtr + oddOff);
        const tr: f32 = wr * or - wi * oi;
        const ti: f32 = wr * oi + wi * or;

        const er: f32 = load<f32>(rePtr + evenOff);
        const ei: f32 = load<f32>(imPtr + evenOff);

        store<f32>(rePtr + evenOff, er + tr);
        store<f32>(imPtr + evenOff, ei + ti);
        store<f32>(rePtr + oddOff, er - tr);
        store<f32>(imPtr + oddOff, ei - ti);

        twIdx += step;
      }
    }
    halfSize = size;
    step >>= 1;
  }

  if (inverse) {
    const invN: f32 = 1.0 / <f32>TABLE_SIZE;
    for (let i: i32 = 0; i < TABLE_SIZE; i++) {
      const off: usize = <usize>i << 2;
      store<f32>(rePtr + off, load<f32>(rePtr + off) * invN);
      store<f32>(imPtr + off, load<f32>(imPtr + off) * invN);
    }
  }
}
