import "./abort";
import { fft3dForward } from "./fft3d";
import { computeFscCurve, MAX_SHELLS } from "./fsc";
import {
  buildMacromoleculePhantom,
  mapAImPtr,
  mapARePtr,
  mapBImPtr,
  mapBRePtr,
  synthesizeHalfMaps,
} from "./phantom";

@inline
function mix64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

export function benchmark(): u64 {
  buildMacromoleculePhantom();

  const sigmas = [f32(0.45), f32(0.95)];
  const voxelSizes = [1.05, 1.15];
  const seeds = [u64(0x13572468_AABBCCDD), u64(0x24681357_EEFF0011)];

  let digest: u64 = 14695981039346656037;

  for (let run = 0; run < 2; run++) {
    synthesizeHalfMaps(sigmas[run], seeds[run]);
    fft3dForward(mapARePtr, mapAImPtr);
    fft3dForward(mapBRePtr, mapBImPtr);

    const curve = computeFscCurve(
      mapARePtr,
      mapAImPtr,
      mapBRePtr,
      mapBImPtr,
      voxelSizes[run]
    );

    digest = mix64(digest, u64(i64(curve.res0143Angstrom * 10000.0)));
    digest = mix64(digest, u64(i64(curve.res0500Angstrom * 10000.0)));
    digest = mix64(digest, u64(i64(curve.guinierBFactor * 1000.0)));

    for (let s = 0; s < MAX_SHELLS; s++) {
      digest = mix64(digest, u64(i64(curve.fsc[s] * 1000000.0)));
      digest = mix64(digest, u64(i64(curve.fscTrue[s] * 1000000.0)));
    }
  }

  return digest;
}
