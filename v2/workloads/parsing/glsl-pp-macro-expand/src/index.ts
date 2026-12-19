import "./abort";
import {
  gWriter,
  OUT_PTR,
  POOL_PTR,
  EXT_PTR,
  PRAGMA_PTR,
} from "./buffers";
import {
  gVersion,
  gExtCount,
  gPragmaCount,
  gMacroCount,
  gOutLen,
  PROFILE_CORE,
  EXT_ENABLE,
  preprocessGlsl,
} from "./preproc";

function fnvMixU64(h: u64, v: u64): u64 {
  for (let i = 0; i < 8; i++) {
    h ^= (v >> <u64>(i * 8)) & 0xFF;
    h *= 1099511628211;
  }
  return h;
}

function fnvMixMem(h: u64, ptr: usize, len: i32): u64 {
  for (let i = 0; i < len; i++) {
    h ^= <u64>load<u8>(ptr + <usize>i);
    h *= 1099511628211;
  }
  return h;
}

function outContains(sub: string): bool {
  const n = sub.length;
  if (n > gOutLen) return false;
  for (let i = 0; i <= gOutLen - n; i++) {
    let ok = true;
    for (let j = 0; j < n; j++) {
      if (load<u8>(OUT_PTR + <usize>(i + j)) != <u8>sub.charCodeAt(j)) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}

function runGlslKAT(): u64 {
  gWriter.reset();
  gWriter.writeAscii(
    "#version 450 core\n" +
    "#extension GL_KHR_vulkan_glsl : enable\n" +
    "#extension GL_EXT_ray_query : disable\n" +
    "#pragma optimize(on)\n" +
    "/* multi-line\n" +
    "   shader comment */\n" +
    "#define USE_PBR 1\n" +
    "#define FMA3(a, b, c) ((a) * (b) + (c)) // trailing comment\n" +
    "#if __VERSION__ >= 450 && defined(USE_PBR)\n" +
    "vec3 shade(vec3 n, vec3 l) { return vec3(FMA3(n.x, l.x, 0.25)); }\n" +
    "#else\n" +
    "vec3 shade(vec3 n, vec3 l) { return vec3(0.0); }\n" +
    "#endif\n"
  );

  if (preprocessGlsl(gWriter.pos) == 0) return 0xDEAD0001;
  if (!gVersion.seen || gVersion.version != 450 || gVersion.profile != PROFILE_CORE) return 0xDEAD0002;
  if (gExtCount != 2 || load<i32>(EXT_PTR + 8) != EXT_ENABLE || load<i32>(EXT_PTR + 16 + 8) != -1) {
    return 0xDEAD0003;
  }
  if (gPragmaCount != 1) return 0xDEAD0004;
  if (!outContains("((n.x) * (l.x) + (0.25))")) return 0xDEAD0005;
  if (outContains("return vec3(0.0);")) return 0xDEAD0006;
  if (outContains("shader comment")) return 0xDEAD0007;
  return 0;
}

function loadShader(idx: i32): i32 {
  gWriter.reset();
  if (idx == 0) {
    gWriter.writeAscii(
      "#version 460 core\n" +
      "#extension GL_ARB_separate_shader_objects : require\n" +
      "#extension GL_EXT_scalar_block_layout : enable\n" +
      "#pragma optimize(on)\n" +
      "#pragma debug(off)\n" +
      "#define MAX_LIGHTS 8\n" +
      "#define SQR(x) ((x) * (x))\n" +
      "#define ATTEN(d, r) (1.0 / (1.0 + SQR((d) / (r))))\n" +
      "/* Vertex layout */\n" +
      "layout(location = 0) in vec3 inPos;\n" +
      "layout(location = 1) in vec3 inNorm;\n" +
      "#if MAX_LIGHTS >= 8\n" +
      "layout(set = 0, binding = 0) uniform LightBuf { vec4 pos[MAX_LIGHTS]; };\n" +
      "#endif\n" +
      "void main() {\n" +
      "  float att = ATTEN(3.5, 10.0); // distance falloff\n" +
      "  gl_Position = vec4(inPos * att, 1.0);\n" +
      "}\n"
    );
  } else if (idx == 1) {
    gWriter.writeAscii(
      "#version 320 es\n" +
      "#extension GL_OES_texture_buffer : warn\n" +
      "#pragma STDGL invariant(all)\n" +
      "#define PI 3.14159265\n" +
      "#define TWO_PI (2.0 * PI)\n" +
      "#ifdef USE_FAST_MATH\n" +
      "precision mediump float;\n" +
      "#else\n" +
      "precision highp float;\n" +
      "#endif\n" +
      "#define FRESNEL(f0, ndotv) ((f0) + (1.0 - (f0)) * pow(1.0 - (ndotv), 5.0))\n" +
      "out vec4 fragColor;\n" +
      "void main() {\n" +
      "  float f = FRESNEL(0.04, 0.72);\n" +
      "  fragColor = vec4(f, f * TWO_PI, 0.0, 1.0);\n" +
      "}\n"
    );
  } else {
    gWriter.writeAscii(
      "#version 450 compatibility\n" +
      "#extension GL_KHR_shader_subgroup_ballot : enable\n" +
      "#extension GL_EXT_nonuniform_qualifier : require\n" +
      "#define WG_SIZE 64\n" +
      "#define TILE_IDX(gx, ly) (((gx) * WG_SIZE) + (ly))\n" +
      "#line 100 1\n" +
      "layout(local_size_x = WG_SIZE, local_size_y = 1) in;\n" +
      "#if __VERSION__ == 450 && !defined(DISABLE_SUBGROUP)\n" +
      "#define READ_LANE(x) subgroupBroadcastFirst(x)\n" +
      "#else\n" +
      "#define READ_LANE(x) (x)\n" +
      "#endif\n" +
      "void main() {\n" +
      "  uint slot = TILE_IDX(gl_WorkGroupID.x, gl_LocalInvocationID.x);\n" +
      "  uint v = READ_LANE(slot);\n" +
      "}\n"
    );
  }
  return gWriter.pos;
}

export function benchmark(): u64 {
  const kat = runGlslKAT();
  if (kat != 0) return kat;

  let h: u64 = 14695981039346656037;
  for (let round = 0; round < 16; round++) {
    for (let s = 0; s < 3; s++) {
      const len = loadShader(s);
      if (preprocessGlsl(len) == 0) return 0xDEAD0010;
      h = fnvMixU64(h, <u64>gVersion.version);
      h = fnvMixU64(h, <u64>gVersion.profile);
      h = fnvMixU64(h, <u64>gExtCount);
      h = fnvMixU64(h, <u64>gPragmaCount);
      h = fnvMixU64(h, <u64>gMacroCount);
      for (let e = 0; e < gExtCount; e++) {
        const base = EXT_PTR + <usize>(e * 16);
        const nOff = <i32>load<u32>(base);
        const nLen = <i32>load<u32>(base + 4);
        const beh = load<i32>(base + 8);
        h = fnvMixMem(h, POOL_PTR + <usize>nOff, nLen);
        h = fnvMixU64(h, <u64>beh);
      }
      for (let p = 0; p < gPragmaCount; p++) {
        const base = PRAGMA_PTR + <usize>(p * 16);
        const pOff = <i32>load<u32>(base);
        const pLen = <i32>load<u32>(base + 4);
        h = fnvMixMem(h, POOL_PTR + <usize>pOff, pLen);
      }
      h = fnvMixMem(h, OUT_PTR, gOutLen);
    }
  }
  return h;
}
