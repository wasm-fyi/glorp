// Dekker NeuQuant (1994) Kohonen 1D self-organizing color quantizer
// Pure fixed-point implementation backed by static memory.data() tables.

export const NETSIZE: i32 = 256;
const MAXNETPOS: i32 = NETSIZE - 1;
const NETBIASSHIFT: i32 = 4;
const NCYCLES: i32 = 100;

const INTBIASSHIFT: i32 = 16;
const INTBIAS: i32 = 1 << INTBIASSHIFT;
const GAMMASHIFT: i32 = 10;
const BETASHIFT: i32 = 10;
const BETA: i32 = INTBIAS >> BETASHIFT;
const BETAGAMMA: i32 = INTBIAS << (GAMMASHIFT - BETASHIFT);

const INITRAD: i32 = NETSIZE >> 3;
const RADIUSBIASSHIFT: i32 = 6;
const RADIUSBIAS: i32 = 1 << RADIUSBIASSHIFT;
const INITRADIUS: i32 = INITRAD * RADIUSBIAS;
const RADIUSDEC: i32 = 30;

const ALPHABIASSHIFT: i32 = 10;
const INITALPHA: i32 = 1 << ALPHABIASSHIFT;

const RADBIASSHIFT: i32 = 8;
const RADBIAS: i32 = 1 << RADBIASSHIFT;
const ALPHARADBSHIFT: i32 = ALPHABIASSHIFT + RADBIASSHIFT;
const ALPHARADBIAS: i32 = 1 << ALPHARADBSHIFT;

const PRIME1: i32 = 499;
const PRIME2: i32 = 491;
const PRIME3: i32 = 487;
const PRIME4: i32 = 503;
const MINPICTUREBYTES: i32 = 3 * PRIME4;

// Each neuron stores 4 x i32: [B, G, R, original_index]
const netBuf: usize = memory.data(NETSIZE * 16);
const netIndexBuf: usize = memory.data(NETSIZE * 4);
const biasBuf: usize = memory.data(NETSIZE * 4);
const freqBuf: usize = memory.data(NETSIZE * 4);
const radPowerBuf: usize = memory.data(INITRAD * 4);
export const paletteRgbBuf: usize = memory.data(NETSIZE * 3);

@inline
function getNet(i: i32, c: i32): i32 {
  return load<i32>(netBuf + (((i << 2) + c) as usize << 2));
}

@inline
function setNet(i: i32, c: i32, v: i32): void {
  store<i32>(netBuf + (((i << 2) + c) as usize << 2), v);
}

@inline
function getBias(i: i32): i32 {
  return load<i32>(biasBuf + ((i as usize) << 2));
}

@inline
function setBias(i: i32, v: i32): void {
  store<i32>(biasBuf + ((i as usize) << 2), v);
}

@inline
function getFreq(i: i32): i32 {
  return load<i32>(freqBuf + ((i as usize) << 2));
}

@inline
function setFreq(i: i32, v: i32): void {
  store<i32>(freqBuf + ((i as usize) << 2), v);
}

@inline
function getNetIndex(g: i32): i32 {
  return load<i32>(netIndexBuf + ((g as usize) << 2));
}

@inline
function setNetIndex(g: i32, v: i32): void {
  store<i32>(netIndexBuf + ((g as usize) << 2), v);
}

@inline
function getRadPower(i: i32): i32 {
  return load<i32>(radPowerBuf + ((i as usize) << 2));
}

@inline
function setRadPower(i: i32, v: i32): void {
  store<i32>(radPowerBuf + ((i as usize) << 2), v);
}

export function initNet(): void {
  const initFreq = INTBIAS / NETSIZE;
  for (let i: i32 = 0; i < NETSIZE; i++) {
    const v = (i << (NETBIASSHIFT + 8)) / NETSIZE;
    setNet(i, 0, v);
    setNet(i, 1, v);
    setNet(i, 2, v);
    setNet(i, 3, i);
    setFreq(i, initFreq);
    setBias(i, 0);
  }
}

function contest(b: i32, g: i32, r: i32): i32 {
  let bestd: i32 = ~(1 << 31);
  let bestbiasd: i32 = bestd;
  let bestpos: i32 = -1;
  let bestbiaspos: i32 = bestpos;

  for (let i: i32 = 0; i < NETSIZE; i++) {
    let dist: i32 = getNet(i, 0) - b;
    if (dist < 0) dist = -dist;
    let a: i32 = getNet(i, 1) - g;
    if (a < 0) a = -a;
    dist += a;
    a = getNet(i, 2) - r;
    if (a < 0) a = -a;
    dist += a;

    if (dist < bestd) {
      bestd = dist;
      bestpos = i;
    }

    const biasVal = getBias(i);
    const biasdist = dist - (biasVal >> (INTBIASSHIFT - NETBIASSHIFT));
    if (biasdist < bestbiasd) {
      bestbiasd = biasdist;
      bestbiaspos = i;
    }

    const f = getFreq(i);
    const betafreq = f >> BETASHIFT;
    setFreq(i, f - betafreq);
    setBias(i, biasVal + (betafreq << GAMMASHIFT));
  }

  setFreq(bestpos, getFreq(bestpos) + BETA);
  setBias(bestpos, getBias(bestpos) - BETAGAMMA);
  return bestbiaspos;
}

function altersingle(alpha: i32, i: i32, b: i32, g: i32, r: i32): void {
  const nb = getNet(i, 0);
  const ng = getNet(i, 1);
  const nr = getNet(i, 2);
  setNet(i, 0, nb - (alpha * (nb - b)) / INITALPHA);
  setNet(i, 1, ng - (alpha * (ng - g)) / INITALPHA);
  setNet(i, 2, nr - (alpha * (nr - r)) / INITALPHA);
}

function alterneigh(rad: i32, i: i32, b: i32, g: i32, r: i32): void {
  let lo: i32 = i - rad;
  if (lo < -1) lo = -1;
  let hi: i32 = i + rad;
  if (hi > NETSIZE) hi = NETSIZE;

  let j: i32 = i + 1;
  let k: i32 = i - 1;
  let m: i32 = 1;

  while (j < hi || k > lo) {
    const a = getRadPower(m);
    m++;
    if (j < hi) {
      const nb = getNet(j, 0);
      const ng = getNet(j, 1);
      const nr = getNet(j, 2);
      setNet(j, 0, nb - (a * (nb - b)) / ALPHARADBIAS);
      setNet(j, 1, ng - (a * (ng - g)) / ALPHARADBIAS);
      setNet(j, 2, nr - (a * (nr - r)) / ALPHARADBIAS);
      j++;
    }
    if (k > lo) {
      const nb = getNet(k, 0);
      const ng = getNet(k, 1);
      const nr = getNet(k, 2);
      setNet(k, 0, nb - (a * (nb - b)) / ALPHARADBIAS);
      setNet(k, 1, ng - (a * (ng - g)) / ALPHARADBIAS);
      setNet(k, 2, nr - (a * (nr - r)) / ALPHARADBIAS);
      k--;
    }
  }
}

export function learn(rgbPtr: usize, lengthCount: i32, sampleFac: i32): void {
  let alphadec: i32 = 30 + ((sampleFac - 1) / 3);
  const samplePixels = lengthCount / (3 * sampleFac);
  let delta = samplePixels / NCYCLES;
  if (delta < 1) delta = 1;

  let alpha: i32 = INITALPHA;
  let radius: i32 = INITRADIUS;
  let rad: i32 = radius >> RADIUSBIASSHIFT;
  if (rad <= 1) rad = 0;

  for (let i: i32 = 0; i < rad; i++) {
    setRadPower(i, alpha * (((rad * rad - i * i) * RADBIAS) / (rad * rad)));
  }

  let step: i32;
  if (lengthCount < MINPICTUREBYTES) {
    step = 3;
  } else if ((lengthCount % PRIME1) !== 0) {
    step = 3 * PRIME1;
  } else if ((lengthCount % PRIME2) !== 0) {
    step = 3 * PRIME2;
  } else if ((lengthCount % PRIME3) !== 0) {
    step = 3 * PRIME3;
  } else {
    step = 3 * PRIME4;
  }

  let pixOffset: i32 = 0;
  for (let i: i32 = 0; i < samplePixels; i++) {
    const p = rgbPtr + (pixOffset as usize);
    const r = (load<u8>(p) as i32) << NETBIASSHIFT;
    const g = (load<u8>(p + 1) as i32) << NETBIASSHIFT;
    const b = (load<u8>(p + 2) as i32) << NETBIASSHIFT;

    const winner = contest(b, g, r);
    altersingle(alpha, winner, b, g, r);
    if (rad !== 0) {
      alterneigh(rad, winner, b, g, r);
    }

    pixOffset += step;
    if (pixOffset >= lengthCount) {
      pixOffset -= lengthCount;
    }

    if (((i + 1) % delta) === 0) {
      alpha -= alpha / alphadec;
      radius -= radius / RADIUSDEC;
      rad = radius >> RADIUSBIASSHIFT;
      if (rad <= 1) rad = 0;
      for (let j: i32 = 0; j < rad; j++) {
        setRadPower(j, alpha * (((rad * rad - j * j) * RADBIAS) / (rad * rad)));
      }
    }
  }
}

export function unbiasAndBuildIndex(): void {
  // Unbias fixed-point weights down to [0..255] and export RGB palette
  for (let i: i32 = 0; i < NETSIZE; i++) {
    let b = getNet(i, 0) >> NETBIASSHIFT;
    let g = getNet(i, 1) >> NETBIASSHIFT;
    let r = getNet(i, 2) >> NETBIASSHIFT;
    if (b < 0) b = 0; else if (b > 255) b = 255;
    if (g < 0) g = 0; else if (g > 255) g = 255;
    if (r < 0) r = 0; else if (r > 255) r = 255;
    setNet(i, 0, b);
    setNet(i, 1, g);
    setNet(i, 2, r);
    setNet(i, 3, i);

    const poff = paletteRgbBuf + ((i * 3) as usize);
    store<u8>(poff, r as u8);
    store<u8>(poff + 1, g as u8);
    store<u8>(poff + 2, b as u8);
  }

  // Sort neurons by green channel for inxsearch acceleration
  let previouscol: i32 = 0;
  let startpos: i32 = 0;
  for (let i: i32 = 0; i < NETSIZE; i++) {
    let smallpos: i32 = i;
    let smallval: i32 = getNet(i, 1);
    for (let j: i32 = i + 1; j < NETSIZE; j++) {
      const gj = getNet(j, 1);
      if (gj < smallval) {
        smallpos = j;
        smallval = gj;
      }
    }
    if (i !== smallpos) {
      for (let c: i32 = 0; c < 4; c++) {
        const tmp = getNet(i, c);
        setNet(i, c, getNet(smallpos, c));
        setNet(smallpos, c, tmp);
      }
    }
    if (smallval !== previouscol) {
      setNetIndex(previouscol, (startpos + i) >> 1);
      for (let j: i32 = previouscol + 1; j < smallval; j++) {
        setNetIndex(j, i);
      }
      previouscol = smallval;
      startpos = i;
    }
  }
  setNetIndex(previouscol, (startpos + MAXNETPOS) >> 1);
  for (let j: i32 = previouscol + 1; j < 256; j++) {
    setNetIndex(j, MAXNETPOS);
  }
}

export function inxsearch(r: i32, g: i32, b: i32): i32 {
  let bestd: i32 = 1000;
  let best: i32 = -1;
  let i: i32 = getNetIndex(g);
  let j: i32 = i - 1;

  while (i < NETSIZE || j >= 0) {
    if (i < NETSIZE) {
      let dist: i32 = getNet(i, 1) - g;
      if (dist >= bestd) {
        i = NETSIZE;
      } else {
        let a: i32 = getNet(i, 0) - b;
        if (a < 0) a = -a;
        dist += a;
        if (dist < bestd) {
          a = getNet(i, 2) - r;
          if (a < 0) a = -a;
          dist += a;
          if (dist < bestd) {
            bestd = dist;
            best = getNet(i, 3);
          }
        }
        i++;
      }
    }
    if (j >= 0) {
      let dist: i32 = g - getNet(j, 1);
      if (dist >= bestd) {
        j = -1;
      } else {
        let a: i32 = getNet(j, 0) - b;
        if (a < 0) a = -a;
        dist += a;
        if (dist < bestd) {
          a = getNet(j, 2) - r;
          if (a < 0) a = -a;
          dist += a;
          if (dist < bestd) {
            bestd = dist;
            best = getNet(j, 3);
          }
        }
        j--;
      }
    }
  }
  return best;
}
