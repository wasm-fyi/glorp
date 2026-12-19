import "./abort";
import {
  N_CELLS,
  specHRe,
  specHIm,
  specDxRe,
  specDxIm,
  specDzRe,
  specDzIm,
  specSxRe,
  specSxIm,
  specSzRe,
  specSzIm,
  normalRGBA,
  initPhillipsSpectrum,
  evaluateSpectrumAtTime,
} from "./spectrum";
import { initFFT64Tables, ifft2dField, synthesizeSurfaceField } from "./fft2d";

@inline
function fnv1a64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

export function benchmark(): u64 {
  initPhillipsSpectrum();
  initFFT64Tables();

  let h: u64 = 14695981039346656037;
  const lambdaChop: f32 = 1.25;

  for (let frame: i32 = 0; frame < 4; frame++) {
    const t: f32 = <f32>frame * <f32>0.75;
    evaluateSpectrumAtTime(t);

    ifft2dField(specHRe, specHIm);
    ifft2dField(specDxRe, specDxIm);
    ifft2dField(specDzRe, specDzIm);
    ifft2dField(specSxRe, specSxIm);
    ifft2dField(specSzRe, specSzIm);

    const frameEnergy = synthesizeSurfaceField(lambdaChop);
    h = fnv1a64(h, reinterpret<u64>(frameEnergy));

    // Mix quantized normal+foam bytes and displaced heights
    const rgbaPtr = changetype<usize>(normalRGBA);
    for (let i: i32 = 0; i < N_CELLS; i += 4) {
      const packed = load<u32>(rgbaPtr + <usize>(i << 2));
      h = fnv1a64(h, <u64>packed);
      h = fnv1a64(h, <u64>reinterpret<u32>(unchecked(specHRe[i])));
    }
  }

  return h;
}
