package main

const shaderPBR = `
/* PBR Physically Based Rendering Shader
   /* Nested block comment per WGSL §3.2: metallic-roughness + PCF shadows */
*/
diagnostic(off, derivative_uniformity);

alias Vec3 = vec3<f32>;
alias Mat4 = mat4x4<f32>;

const PI: f32 = 3.14159265359;
const MAX_LIGHTS: u32 = 16u;
override SHADOW_BIAS: f32 = 0.0025;

struct CameraUniforms {
    view_proj: mat4x4<f32>,
    inv_view: mat4x4<f32>,
    eye_pos: vec3<f32>,
    exposure: f32,
    @align(16) frustum_planes: array<vec4<f32>, 6>,
};

struct PointLight {
    position: vec3<f32>,
    radius: f32,
    color: vec3<f32>,
    intensity: f32,
};

struct MaterialParams {
    base_color: vec4<f32>,
    metallic: f32,
    roughness: f32,
    ao_strength: f32,
    @size(16) emissive_factor: vec3<f32>,
};

struct VertexInput {
    @location(0) position: vec3<f32>,
    @location(1) normal: vec3<f32>,
    @location(2) tangent: vec4<f32>,
    @location(3) uv: vec2<f32>,
};

struct VertexOutput {
    @builtin(position) clip_pos: vec4<f32>,
    @location(0) world_pos: vec3<f32>,
    @location(1) world_normal: vec3<f32>,
    @location(2) world_tangent: vec4<f32>,
    @location(3) uv: vec2<f32>,
    @location(4) @interpolate(flat) mat_index: u32,
};

@group(0) @binding(0) var<uniform> u_camera: CameraUniforms;
@group(0) @binding(1) var<storage, read> s_lights: array<PointLight>;
@group(0) @binding(2) var<uniform> u_model: mat4x4<f32>;
@group(1) @binding(0) var<uniform> u_material: MaterialParams;
@group(1) @binding(1) var t_albedo: texture_2d<f32>;
@group(1) @binding(2) var t_normal: texture_2d<f32>;
@group(1) @binding(3) var s_linear: sampler;
@group(1) @binding(4) var t_shadow: texture_depth_2d;
@group(1) @binding(5) var s_shadow: sampler_comparison;

@vertex
fn vs_main(in: VertexInput, @builtin(instance_index) inst_id: u32) -> VertexOutput {
    var out: VertexOutput;
    let world4: vec4<f32> = u_model * vec4<f32>(in.position, 1.0);
    out.world_pos = world4.xyz;
    out.clip_pos = u_camera.view_proj * world4;
    let normal_mat: mat3x3<f32> = mat3x3<f32>(
        u_model[0].xyz,
        u_model[1].xyz,
        u_model[2].xyz
    );
    out.world_normal = normalize(normal_mat * in.normal);
    out.world_tangent = vec4<f32>(normalize(normal_mat * in.tangent.xyz), in.tangent.w);
    out.uv = in.uv;
    out.mat_index = inst_id;
    return out;
}

fn distribution_ggx(n_dot_h: f32, roughness: f32) -> f32 {
    let a: f32 = roughness * roughness;
    let a2: f32 = a * a;
    let denom: f32 = n_dot_h * n_dot_h * (a2 - 1.0) + 1.0;
    return a2 / max(PI * denom * denom, 0.00001);
}

fn geometry_schlick(n_dot_v: f32, roughness: f32) -> f32 {
    let r: f32 = roughness + 1.0;
    let k: f32 = (r * r) / 8.0;
    return n_dot_v / (n_dot_v * (1.0 - k) + k);
}

fn fresnel_schlick(cos_theta: f32, f0: vec3<f32>) -> vec3<f32> {
    let t: f32 = clamp(1.0 - cos_theta, 0.0, 1.0);
    return f0 + (vec3<f32>(1.0) - f0) * pow(t, 5.0);
}

@fragment
fn fs_main(in: VertexOutput) -> @location(0) vec4<f32> {
    let tex_color: vec4<f32> = textureSample(t_albedo, s_linear, in.uv);
    let albedo: vec3<f32> = tex_color.rgb * u_material.base_color.rgb;
    if (tex_color.a < 0.05) {
        discard;
    }

    let n_sample: vec3<f32> = textureSample(t_normal, s_linear, in.uv).xyz * 2.0 - vec3<f32>(1.0);
    let N0: vec3<f32> = normalize(in.world_normal);
    let T: vec3<f32> = normalize(in.world_tangent.xyz - N0 * dot(N0, in.world_tangent.xyz));
    let B: vec3<f32> = cross(N0, T) * in.world_tangent.w;
    let tbn: mat3x3<f32> = mat3x3<f32>(T, B, N0);
    let N: vec3<f32> = normalize(tbn * n_sample);
    let V: vec3<f32> = normalize(u_camera.eye_pos - in.world_pos);
    let n_dot_v: f32 = max(dot(N, V), 0.001);
    let f0: vec3<f32> = mix(vec3<f32>(0.04), albedo, u_material.metallic);

    var lo: vec3<f32> = vec3<f32>(0.0);
    let light_cnt: u32 = min(arrayLength(&s_lights), MAX_LIGHTS);
    for (var i: u32 = 0u; i < light_cnt; i++) {
        let light: PointLight = s_lights[i];
        let to_light: vec3<f32> = light.position - in.world_pos;
        let dist: f32 = length(to_light);
        if (dist < light.radius && light.intensity > 0.0) {
            let L: vec3<f32> = to_light / max(dist, 0.0001);
            let H: vec3<f32> = normalize(V + L);
            let atten: f32 = light.intensity / (dist * dist + 1.0);
            let radiance: vec3<f32> = light.color * atten;
            let n_dot_l: f32 = max(dot(N, L), 0.0);
            let n_dot_h: f32 = max(dot(N, H), 0.0);
            let d_term: f32 = distribution_ggx(n_dot_h, u_material.roughness);
            let g_term: f32 = geometry_schlick(n_dot_v, u_material.roughness) * geometry_schlick(n_dot_l, u_material.roughness);
            let f_term: vec3<f32> = fresnel_schlick(max(dot(H, V), 0.0), f0);
            let spec: vec3<f32> = (d_term * g_term * f_term) / max(4.0 * n_dot_v * n_dot_l, 0.0001);
            let kd: vec3<f32> = (vec3<f32>(1.0) - f_term) * (1.0 - u_material.metallic);
            lo += (kd * albedo / PI + spec) * radiance * n_dot_l;
        }
    }

    let shadow: f32 = textureSampleCompare(t_shadow, s_shadow, in.uv, in.clip_pos.z - SHADOW_BIAS);
    let color: vec3<f32> = lo * (0.25 + 0.75 * shadow) + u_material.emissive_factor;
    let mapped: vec3<f32> = vec3<f32>(1.0) - exp(-color * u_camera.exposure);
    return vec4<f32>(mapped, tex_color.a);
}
`

const shaderComputeGEMM = `
enable f16;

const TILE: u32 = 16u;
const_assert TILE == 16u;

struct GemmDims {
    M: u32,
    N: u32,
    K: u32,
    alpha: f32,
    beta: f32,
    pad0: u32,
    pad1: u32,
    pad2: u32,
};

@group(0) @binding(0) var<uniform> dims: GemmDims;
@group(0) @binding(1) var<storage, read> matA: array<vec4<f32>>;
@group(0) @binding(2) var<storage, read> matB: array<vec4<f32>>;
@group(0) @binding(3) var<storage, read_write> matC: array<vec4<f32>>;

var<workgroup> tileA: array<array<vec4<f32>, 16>, 16>;
var<workgroup> tileB: array<array<vec4<f32>, 16>, 16>;
var<workgroup> wg_counters: array<atomic<u32>, 16>;

@compute @workgroup_size(16, 16, 1)
fn gemm_tiled(
    @builtin(global_invocation_id) gid: vec3<u32>,
    @builtin(local_invocation_id) lid: vec3<u32>,
    @builtin(workgroup_id) wid: vec3<u32>
) {
    let row: u32 = gid.y;
    let col: u32 = gid.x;
    var acc: vec4<f32> = vec4<f32>(0.0, 0.0, 0.0, 0.0);
    let num_tiles: u32 = (dims.K + TILE - 1u) / TILE;

    for (var t: u32 = 0u; t < num_tiles; t++) {
        let a_col: u32 = t * TILE + lid.x;
        let b_row: u32 = t * TILE + lid.y;
        if (row < dims.M && a_col < dims.K) {
            tileA[lid.y][lid.x] = matA[row * dims.K + a_col];
        } else {
            tileA[lid.y][lid.x] = vec4<f32>(0.0);
        }
        if (b_row < dims.K && col < dims.N) {
            tileB[lid.y][lid.x] = matB[b_row * dims.N + col];
        } else {
            tileB[lid.y][lid.x] = vec4<f32>(0.0);
        }
        workgroupBarrier();

        for (var k: u32 = 0u; k < TILE; k++) {
            let va: vec4<f32> = tileA[lid.y][k];
            let vb: vec4<f32> = tileB[k][lid.x];
            acc = fma(va, vb, acc);
        }
        workgroupBarrier();
    }

    if (row < dims.M && col < dims.N) {
        let out_idx: u32 = row * dims.N + col;
        let prev: vec4<f32> = matC[out_idx];
        matC[out_idx] = acc * dims.alpha + prev * dims.beta;
        let _cnt: u32 = atomicAdd(&wg_counters[lid.y], 1u);
        _ = _cnt;
    }
}
`

const shaderRaymarchSDF = `
struct RayUniforms {
    resolution: vec2<f32>,
    time: f32,
    max_steps: u32,
    cam_rot: mat3x3<f32>,
    cam_pos: vec3<f32>,
    fov_scale: f32,
};

struct HitInfo {
    dist: f32,
    mat_id: u32,
    ao: f32,
    steps: u32,
};

@group(0) @binding(0) var<uniform> u_ray: RayUniforms;

fn hash_u32(v_in: u32) -> u32 {
    var x: u32 = v_in;
    x = ((x >> 16u) ^ x) * 0x45d9f3bu;
    x = ((x >> 16u) ^ x) * 0x45d9f3bu;
    x = (x >> 16u) ^ x;
    return x;
}

fn sd_box(p: vec3<f32>, b: vec3<f32>) -> f32 {
    let q: vec3<f32> = abs(p) - b;
    return length(max(q, vec3<f32>(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0);
}

fn sd_torus(p: vec3<f32>, t: vec2<f32>) -> f32 {
    let q: vec2<f32> = vec2<f32>(length(p.xz) - t.x, p.y);
    return length(q) - t.y;
}

fn map_scene(p: vec3<f32>) -> vec2<f32> {
    let d_plane: f32 = p.y + 1.0;
    let d_box: f32 = sd_box(p - vec3<f32>(-1.5, 0.2, 0.0), vec3<f32>(0.75, 0.75, 0.75));
    let d_tor: f32 = sd_torus(p - vec3<f32>(1.5, 0.4, 0.0), vec2<f32>(0.8, 0.25));
    var res: vec2<f32> = vec2<f32>(d_plane, 1.0);
    if (d_box < res.x) {
        res = vec2<f32>(d_box, 2.0);
    }
    if (d_tor < res.x) {
        res = vec2<f32>(d_tor, 3.0);
    }
    return res;
}

fn march_ray(ro: vec3<f32>, rd: vec3<f32>) -> HitInfo {
    var t: f32 = 0.01;
    var step: u32 = 0u;
    var mat_id: u32 = 0u;
    loop {
        let p: vec3<f32> = ro + rd * t;
        let h: vec2<f32> = map_scene(p);
        if (h.x < 0.001) {
            mat_id = u32(h.y);
            break;
        }
        t += h.x;
        continuing {
            step++;
            break if step >= u_ray.max_steps || t > 100.0;
        }
    }
    return HitInfo(t, mat_id, 1.0 - f32(step) / f32(max(u_ray.max_steps, 1u)), step);
}

@fragment
fn fs_raymarch(@builtin(position) frag_coord: vec4<f32>) -> @location(0) vec4<f32> {
    let uv: vec2<f32> = (frag_coord.xy - 0.5 * u_ray.resolution) / u_ray.resolution.y;
    let rd: vec3<f32> = normalize(u_ray.cam_rot * vec3<f32>(uv.x, uv.y, u_ray.fov_scale));
    let hit: HitInfo = march_ray(u_ray.cam_pos, rd);

    var base_col: vec3<f32> = vec3<f32>(0.08, 0.12, 0.22);
    switch hit.mat_id {
        case 1u: {
            let hbits: u32 = bitcast<u32>(hit.dist);
            let jitter: f32 = f32(hash_u32(hbits) & 255u) / 255.0;
            base_col = vec3<f32>(0.4 + 0.1 * jitter, 0.42, 0.45);
        }
        case 2u, 3u: {
            base_col = select(vec3<f32>(0.9, 0.3, 0.2), vec3<f32>(0.2, 0.7, 0.9), hit.mat_id == 3u);
        }
        default: {
            base_col = mix(vec3<f32>(0.05, 0.08, 0.15), vec3<f32>(0.4, 0.6, 0.9), clamp(rd.y * 0.5 + 0.5, 0.0, 1.0));
        }
    }
    let fog: f32 = exp(-0.02 * hit.dist * hit.dist);
    return vec4<f32>(base_col * hit.ao * fog, 1.0);
}
`

const shaderSkinningAndRadix = `
struct BonePalette {
    @align(16) joints: array<mat4x4<f32>, 64>,
    inv_bind: array<mat4x4<f32>, 64>,
};

struct SkinVertex {
    pos: vec3<f32>,
    pad0: f32,
    nrm: vec3<f32>,
    pad1: f32,
    joints: vec4<u32>,
    weights: vec4<f32>,
};

struct RadixConfig {
    count: u32,
    shift: u32,
    pass_id: u32,
    flags: u32,
};

@group(0) @binding(0) var<uniform> u_bones: BonePalette;
@group(0) @binding(1) var<storage, read> in_verts: array<SkinVertex>;
@group(0) @binding(2) var<storage, read_write> out_pos: array<vec4<f32>>;
@group(1) @binding(0) var<uniform> u_radix: RadixConfig;
@group(1) @binding(1) var<storage, read> keys_in: array<u32>;
@group(1) @binding(2) var<storage, read_write> histogram: array<atomic<u32>, 256>;

var<private> scratch_seed: u32 = 0x12345678u;

fn blend_skin_matrix(j: vec4<u32>, w: vec4<f32>) -> mat4x4<f32> {
    let m0: mat4x4<f32> = u_bones.joints[j.x] * u_bones.inv_bind[j.x];
    let m1: mat4x4<f32> = u_bones.joints[j.y] * u_bones.inv_bind[j.y];
    let m2: mat4x4<f32> = u_bones.joints[j.z] * u_bones.inv_bind[j.z];
    let m3: mat4x4<f32> = u_bones.joints[j.w] * u_bones.inv_bind[j.w];
    return m0 * w.x + m1 * w.y + m2 * w.z + m3 * w.w;
}

@compute @workgroup_size(64, 1, 1)
fn cs_skin_and_hist(@builtin(global_invocation_id) gid: vec3<u32>) {
    let idx: u32 = gid.x;
    if (idx < u_radix.count && idx >= 0u) {
        let v: SkinVertex = in_verts[idx];
        let skin_mat: mat4x4<f32> = blend_skin_matrix(v.joints, v.weights);
        let skinned: vec4<f32> = skin_mat * vec4<f32>(v.pos, 1.0);
        let det: f32 = determinant(skin_mat);
        let tr: mat4x4<f32> = transpose(skin_mat);
        let adj: vec4<f32> = tr * vec4<f32>(v.nrm, 0.0);
        out_pos[idx] = skinned + adj * clamp(det, -1.0, 1.0) * 0.001;

        let key: u32 = keys_in[idx];
        let bucket: u32 = (key >> u_radix.shift) & 255u;
        if (bucket < 256u && key > 0u) {
            let old_val: u32 = atomicAdd(&histogram[bucket], 1u);
            scratch_seed = (scratch_seed ^ old_val) + (bucket << 3u);
        }
    }
}
`

var corpusShaders = [...]string{
	shaderPBR,
	shaderComputeGEMM,
	shaderRaymarchSDF,
	shaderSkinningAndRadix,
}

// Static scratch buffer for procedurally generated WGSL shader modules (zero heap alloc!)
var gSynthBuf [8192]byte

func appendBytes(buf []byte, n int, s string) int {
	for i := 0; i < len(s) && n < len(buf); i++ {
		buf[n] = s[i]
		n++
	}
	return n
}

func appendUint(buf []byte, n int, v uint32) int {
	var tmp [12]byte
	k := 0
	if v == 0 {
		tmp[0] = '0'
		k = 1
	} else {
		for v > 0 {
			tmp[k] = byte('0' + (v % 10))
			v /= 10
			k++
		}
	}
	for k > 0 && n < len(buf) {
		k--
		buf[n] = tmp[k]
		n++
	}
	return n
}

// buildProceduralShader synthesizes a parameterized WebGPU WGSL shader module
// exercising nested templates `array<vec4<f32>, N>`, matrix chains, swizzles,
// bit-shifts vs template-closes, and comparison disambiguation.
func buildProceduralShader(variant uint32) []byte {
	n := 0
	wgSize := uint32(16 + (variant%4)*16)
	cascades := uint32(2 + (variant % 4))
	steps := uint32(4 + (variant % 5))

	n = appendBytes(gSynthBuf[:], n, "struct CascadeBlock {\n  @align(16) mats: array<mat4x4<f32>, ")
	n = appendUint(gSynthBuf[:], n, cascades)
	n = appendBytes(gSynthBuf[:], n, ">,\n  splits: vec4<f32>,\n  @size(32) bias: vec3<f32>,\n};\n")
	n = appendBytes(gSynthBuf[:], n, "@group(0) @binding(0) var<uniform> u_casc: CascadeBlock;\n")
	n = appendBytes(gSynthBuf[:], n, "@group(0) @binding(1) var<storage, read_write> s_buf: array<vec4<f32>>;\n")
	n = appendBytes(gSynthBuf[:], n, "var<workgroup> shared_tiles: array<array<vec4<f32>, 8>, ")
	n = appendUint(gSynthBuf[:], n, cascades)
	n = appendBytes(gSynthBuf[:], n, ">;\n")

	n = appendBytes(gSynthBuf[:], n, "@compute @workgroup_size(")
	n = appendUint(gSynthBuf[:], n, wgSize)
	n = appendBytes(gSynthBuf[:], n, ", 1, 1)\nfn cs_cascade_eval(@builtin(global_invocation_id) gid: vec3<u32>, @builtin(local_invocation_id) lid: vec3<u32>) {\n")
	n = appendBytes(gSynthBuf[:], n, "  let idx: u32 = gid.x;\n")
	n = appendBytes(gSynthBuf[:], n, "  var p: vec4<f32> = s_buf[idx];\n")
	n = appendBytes(gSynthBuf[:], n, "  var acc: vec3<f32> = p.xyz;\n")
	n = appendBytes(gSynthBuf[:], n, "  let mask_ok: bool = (idx < ")
	n = appendUint(gSynthBuf[:], n, wgSize*4)
	n = appendBytes(gSynthBuf[:], n, "u && gid.y > 0u) || (lid.x < 8u && idx >= 1u);\n")

	for s := uint32(0); s < steps; s++ {
		cIdx := s % cascades
		n = appendBytes(gSynthBuf[:], n, "  let q")
		n = appendUint(gSynthBuf[:], n, s)
		n = appendBytes(gSynthBuf[:], n, ": vec4<f32> = u_casc.mats[")
		n = appendUint(gSynthBuf[:], n, cIdx)
		n = appendBytes(gSynthBuf[:], n, "] * vec4<f32>(acc, 1.0);\n")
		n = appendBytes(gSynthBuf[:], n, "  let bits")
		n = appendUint(gSynthBuf[:], n, s)
		n = appendBytes(gSynthBuf[:], n, ": u32 = (bitcast<u32>(q")
		n = appendUint(gSynthBuf[:], n, s)
		n = appendBytes(gSynthBuf[:], n, ".x) >> ")
		n = appendUint(gSynthBuf[:], n, (s%4)+1)
		n = appendBytes(gSynthBuf[:], n, "u) ^ (idx << 2u);\n")
		n = appendBytes(gSynthBuf[:], n, "  acc = mix(acc, q")
		n = appendUint(gSynthBuf[:], n, s)
		n = appendBytes(gSynthBuf[:], n, ".zyx, clamp(f32(bits")
		n = appendUint(gSynthBuf[:], n, s)
		n = appendBytes(gSynthBuf[:], n, " & 63u) * 0.015, 0.0, 1.0));\n")
	}

	n = appendBytes(gSynthBuf[:], n, "  if (mask_ok) {\n")
	n = appendBytes(gSynthBuf[:], n, "    shared_tiles[0][lid.x & 7u] = vec4<f32>(acc + u_casc.bias, dot(acc, p.rgb));\n")
	n = appendBytes(gSynthBuf[:], n, "    workgroupBarrier();\n")
	n = appendBytes(gSynthBuf[:], n, "    s_buf[idx] = shared_tiles[0][(lid.x + 1u) & 7u];\n")
	n = appendBytes(gSynthBuf[:], n, "  }\n}\n")
	return gSynthBuf[:n]
}
