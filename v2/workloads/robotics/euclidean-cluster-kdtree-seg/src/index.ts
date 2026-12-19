import "./abort";
import { generateLidarFrame } from "./pointcloud";
import { filterGroundRansac } from "./ground_filter";
import { kdBuild } from "./kdtree";
import {
  BOX_CLASS,
  BOX_COUNT,
  BOX_MAX_X,
  BOX_MAX_Y,
  BOX_MAX_Z,
  BOX_MIN_X,
  BOX_MIN_Y,
  BOX_MIN_Z,
  extractEuclideanClusters,
} from "./clusterer";

@inline
function fnv1a(h: u64, v: u64): u64 {
  h ^= v;
  return h * 1099511628211;
}

@inline
function quantF32(v: f32, scale: f32): u64 {
  const q = <i32>(v * scale);
  return <u64>(<u32>q);
}

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;

  for (let frame: i32 = 0; frame < 4; frame++) {
    const rawCount = generateLidarFrame(frame);
    const obsCount = filterGroundRansac(rawCount);
    const kdRoot = kdBuild(obsCount);
    const numClusters = extractEuclideanClusters(kdRoot, obsCount, <f32>0.72, 12, 800);

    hash = fnv1a(hash, <u64>obsCount);
    hash = fnv1a(hash, <u64>numClusters);

    for (let c: i32 = 0; c < numClusters; c++) {
      const off = <usize>c << 2;
      hash = fnv1a(hash, <u64>load<i32>(BOX_COUNT + off));
      hash = fnv1a(hash, <u64>load<i32>(BOX_CLASS + off));
      hash = fnv1a(hash, quantF32(load<f32>(BOX_MIN_X + off), <f32>1000.0));
      hash = fnv1a(hash, quantF32(load<f32>(BOX_MIN_Y + off), <f32>1000.0));
      hash = fnv1a(hash, quantF32(load<f32>(BOX_MIN_Z + off), <f32>1000.0));
      hash = fnv1a(hash, quantF32(load<f32>(BOX_MAX_X + off), <f32>1000.0));
      hash = fnv1a(hash, quantF32(load<f32>(BOX_MAX_Y + off), <f32>1000.0));
      hash = fnv1a(hash, quantF32(load<f32>(BOX_MAX_Z + off), <f32>1000.0));
    }
  }

  return hash;
}
