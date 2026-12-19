import { MAX_OBS_POINTS, OBS_X, OBS_Y, OBS_Z } from "./pointcloud";
import { kdRadiusSearch, QUERY_NEIGHBORS } from "./kdtree";

export const MAX_CLUSTERS: i32 = 128;

// Cluster classification labels
export const CLASS_PEDESTRIAN: i32 = 1;
export const CLASS_CYCLIST: i32 = 2;
export const CLASS_VEHICLE: i32 = 3;

const VISITED: usize = memory.data(MAX_OBS_POINTS);
const BFS_QUEUE: usize = memory.data(MAX_OBS_POINTS * 4);
const CLUSTER_PTS: usize = memory.data(MAX_OBS_POINTS * 4);

export const BOX_MIN_X: usize = memory.data(MAX_CLUSTERS * 4);
export const BOX_MIN_Y: usize = memory.data(MAX_CLUSTERS * 4);
export const BOX_MIN_Z: usize = memory.data(MAX_CLUSTERS * 4);
export const BOX_MAX_X: usize = memory.data(MAX_CLUSTERS * 4);
export const BOX_MAX_Y: usize = memory.data(MAX_CLUSTERS * 4);
export const BOX_MAX_Z: usize = memory.data(MAX_CLUSTERS * 4);
export const BOX_COUNT: usize = memory.data(MAX_CLUSTERS * 4);
export const BOX_CLASS: usize = memory.data(MAX_CLUSTERS * 4);

@inline
function classifyBbox(dx: f32, dy: f32, dz: f32, count: i32): i32 {
  const horizMax = dx > dy ? dx : dy;
  const horizMin = dx < dy ? dx : dy;
  if (horizMax > <f32>2.5 || (horizMin > <f32>1.15 && count > 90)) {
    return CLASS_VEHICLE;
  }
  if (horizMax > <f32>1.05 && dz < <f32>2.1) {
    return CLASS_CYCLIST;
  }
  return CLASS_PEDESTRIAN;
}

/**
 * Multi-value return tuple packed via two-step accessor or direct struct-less state.
 * Extracts Euclidean clusters via KD-tree radius queries + BFS queue and fits AABBs.
 */
export function extractEuclideanClusters(
  kdRoot: i32,
  numPoints: i32,
  tolerance: f32,
  minClusterSize: i32,
  maxClusterSize: i32
): i32 {
  memory.fill(VISITED, 0, <usize>numPoints);
  let numClusters: i32 = 0;

  for (let i: i32 = 0; i < numPoints; i++) {
    if (load<u8>(VISITED + <usize>i) != 0) continue;

    store<u8>(VISITED + <usize>i, 1);
    let qHead: i32 = 0;
    let qTail: i32 = 0;
    store<i32>(BFS_QUEUE, i);
    qTail++;

    let clusterLen: i32 = 0;
    while (qHead < qTail) {
      const seedPt = load<i32>(BFS_QUEUE + (<usize>qHead << 2));
      qHead++;

      store<i32>(CLUSTER_PTS + (<usize>clusterLen << 2), seedPt);
      clusterLen++;

      const sOff = <usize>seedPt << 2;
      const sx = load<f32>(OBS_X + sOff);
      const sy = load<f32>(OBS_Y + sOff);
      const sz = load<f32>(OBS_Z + sOff);

      const nFound = kdRadiusSearch(kdRoot, sx, sy, sz, tolerance);
      for (let k: i32 = 0; k < nFound; k++) {
        const nb = load<i32>(QUERY_NEIGHBORS + (<usize>k << 2));
        if (load<u8>(VISITED + <usize>nb) == 0) {
          store<u8>(VISITED + <usize>nb, 1);
          store<i32>(BFS_QUEUE + (<usize>qTail << 2), nb);
          qTail++;
        }
      }
    }

    if (clusterLen >= minClusterSize && clusterLen <= maxClusterSize && numClusters < MAX_CLUSTERS) {
      let minX: f32 = 1e9, minY: f32 = 1e9, minZ: f32 = 1e9;
      let maxX: f32 = -1e9, maxY: f32 = -1e9, maxZ: f32 = -1e9;

      for (let c: i32 = 0; c < clusterLen; c++) {
        const pt = load<i32>(CLUSTER_PTS + (<usize>c << 2));
        const pOff = <usize>pt << 2;
        const x = load<f32>(OBS_X + pOff);
        const y = load<f32>(OBS_Y + pOff);
        const z = load<f32>(OBS_Z + pOff);
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (z < minZ) minZ = z;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
        if (z > maxZ) maxZ = z;
      }

      const cOff = <usize>numClusters << 2;
      store<f32>(BOX_MIN_X + cOff, minX);
      store<f32>(BOX_MIN_Y + cOff, minY);
      store<f32>(BOX_MIN_Z + cOff, minZ);
      store<f32>(BOX_MAX_X + cOff, maxX);
      store<f32>(BOX_MAX_Y + cOff, maxY);
      store<f32>(BOX_MAX_Z + cOff, maxZ);
      store<i32>(BOX_COUNT + cOff, clusterLen);
      store<i32>(BOX_CLASS + cOff, classifyBbox(maxX - minX, maxY - minY, maxZ - minZ, clusterLen));
      numClusters++;
    }
  }

  return numClusters;
}
