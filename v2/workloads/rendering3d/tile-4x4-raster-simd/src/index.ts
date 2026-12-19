import "./abort";
import {
  binTrianglesToTiles,
  clearRasterizer,
  COLOR_BUF_PTR,
  DEPTH_BUF_PTR,
  FB_HEIGHT,
  FB_WIDTH,
  gPixelsShaded,
  gStampsTested,
  gTrivialAccepts,
  gTrivialRejects,
  rasterizeAllTilesSimd,
  setupTriangle,
} from "./raster_simd";
import {
  addGroundPlane,
  buildTorusMesh,
  getModelTriCount,
  submitSceneInstance,
} from "./scene";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  h ^= h >> 33;
  return h;
}

// Verify exact Larrabee rasterizer coverage and 1/z occlusion invariants before running scene benchmark.
function verifyRasterInvariants(): u32 {
  clearRasterizer(0, 0, 0);

  // Far quad [32, 96) x [32, 96) at 1/z = 0.25 (64x64 = 4096 pixels, spans 4 tiles)
  setupTriangle(
    32.0, 32.0, 0.25, 200.0, 40.0, 40.0,
    96.0, 32.0, 0.25, 200.0, 40.0, 40.0,
    96.0, 96.0, 0.25, 200.0, 40.0, 40.0
  );
  setupTriangle(
    32.0, 32.0, 0.25, 200.0, 40.0, 40.0,
    96.0, 96.0, 0.25, 200.0, 40.0, 40.0,
    32.0, 96.0, 0.25, 200.0, 40.0, 40.0
  );

  // Near overlapping quad [48, 80) x [48, 80) at 1/z = 0.75 (32x32 = 1024 pixels)
  setupTriangle(
    48.0, 48.0, 0.75, 40.0, 220.0, 60.0,
    80.0, 48.0, 0.75, 40.0, 220.0, 60.0,
    80.0, 80.0, 0.75, 40.0, 220.0, 60.0
  );
  setupTriangle(
    48.0, 48.0, 0.75, 40.0, 220.0, 60.0,
    80.0, 80.0, 0.75, 40.0, 220.0, 60.0,
    48.0, 80.0, 0.75, 40.0, 220.0, 60.0
  );

  binTrianglesToTiles();
  rasterizeAllTilesSimd();

  let greenCount: u32 = 0;
  let redCount: u32 = 0;
  for (let y: i32 = 0; y < FB_HEIGHT; y++) {
    for (let x: i32 = 0; x < FB_WIDTH; x++) {
      const idx: usize = <usize>(y * FB_WIDTH + x) * 4;
      const col = load<u32>(COLOR_BUF_PTR + idx);
      const r = col & 0xff;
      const g = (col >> 8) & 0xff;
      if (g > 180) greenCount++;
      else if (r > 180) redCount++;
    }
  }

  // Exact area check: near green quad (1024) occludes center of far red quad (4096 - 1024 = 3072)
  if (greenCount != 1024 || redCount != 3072) {
    return 0xDEAD0001;
  }
  return 0;
}

function hashFramebuffer(h: u64): u64 {
  const totalPixels: i32 = FB_WIDTH * FB_HEIGHT;
  for (let i: i32 = 0; i < totalPixels; i += 8) {
    const off: usize = <usize>i * 4;
    const c = load<u64>(COLOR_BUF_PTR + off);
    const zBits = <u64>load<u32>(DEPTH_BUF_PTR + off);
    h = mix64(h, c ^ (zBits << 17));
  }
  return h;
}

export function benchmark(): u64 {
  const err = verifyRasterInvariants();
  if (err != 0) return <u64>err;

  // Build procedural 3D meshes: high-detail torus (24x14*2 = 672 tris) + undulating terrain (8x8*2 = 128 tris)
  buildTorusMesh(24, 14, 1.35, 0.48);
  const torusEnd = getModelTriCount();
  addGroundPlane(8, 3.8, -1.35);
  const totalModelTris = getModelTriCount();

  let digest: u64 = 14695981039346656037;

  // Render 3 camera-orbit frames with multiple torus instances + terrain
  for (let frame: i32 = 0; frame < 3; frame++) {
    clearRasterizer(18, 24, 38);

    const camAngle: f32 = 0.45 + <f32>frame * 0.55;
    const camX: f32 = Mathf.cos(camAngle) * 4.6;
    const camZ: f32 = Mathf.sin(camAngle) * 4.6;
    const camY: f32 = 2.1 + 0.3 * <f32>frame;

    // Ground terrain
    const sGround = submitSceneInstance(
      camX, camY, camZ,
      0.0, 0.0, 0.0, 0.0, 1.0,
      torusEnd, totalModelTris
    );
    // Primary foreground torus
    const sTorus1 = submitSceneInstance(
      camX, camY, camZ,
      0.35 + <f32>frame * 0.4, 0.0, 0.15, 0.0, 1.0,
      0, torusEnd
    );
    // Secondary tilted/offset torus
    const sTorus2 = submitSceneInstance(
      camX, camY, camZ,
      1.1 - <f32>frame * 0.3, -1.2, 0.55, -0.8, 0.62,
      0, torusEnd
    );

    binTrianglesToTiles();
    rasterizeAllTilesSimd();

    digest = mix64(digest, <u64>(sGround + sTorus1 + sTorus2));
    digest = mix64(digest, gStampsTested);
    digest = mix64(digest, gPixelsShaded);
    digest = mix64(digest, gTrivialRejects);
    digest = mix64(digest, gTrivialAccepts);
    digest = hashFramebuffer(digest);
  }

  return digest;
}
