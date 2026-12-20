use alloc::collections::BTreeMap;
use alloc::string::String;
use alloc::vec::Vec;
use bytemuck::cast_slice;
use glam::{Mat4, Quat, Vec2, Vec3};
use serde::{Deserialize, Serialize};

#[derive(Serialize, Deserialize, Clone)]
pub struct GltfAsset {
    pub version: String,
    pub generator: String,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct GltfScene {
    pub name: String,
    pub nodes: Vec<u32>,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct GltfNode {
    pub name: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub mesh: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub children: Option<Vec<u32>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub translation: Option<[f32; 3]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub rotation: Option<[f32; 4]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub scale: Option<[f32; 3]>,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct GltfPrimitive {
    pub attributes: BTreeMap<String, u32>,
    pub indices: u32,
    pub material: u32,
    pub mode: u32,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct GltfMesh {
    pub name: String,
    pub primitives: Vec<GltfPrimitive>,
}

#[derive(Serialize, Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct GltfPbrMetallicRoughness {
    pub base_color_factor: [f32; 4],
    pub metallic_factor: f32,
    pub roughness_factor: f32,
}

#[derive(Serialize, Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct GltfMaterial {
    pub name: String,
    pub pbr_metallic_roughness: GltfPbrMetallicRoughness,
    pub double_sided: bool,
}

#[derive(Serialize, Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct GltfAccessor {
    pub buffer_view: u32,
    #[serde(default)]
    pub byte_offset: u32,
    pub component_type: u32,
    pub count: u32,
    #[serde(rename = "type")]
    pub accessor_type: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub min: Option<Vec<f32>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub max: Option<Vec<f32>>,
}

#[derive(Serialize, Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct GltfBufferView {
    pub buffer: u32,
    #[serde(default)]
    pub byte_offset: u32,
    pub byte_length: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub target: Option<u32>,
}

#[derive(Serialize, Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct GltfBuffer {
    pub byte_length: u32,
}

#[derive(Serialize, Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct GltfRoot {
    pub asset: GltfAsset,
    pub scene: u32,
    pub scenes: Vec<GltfScene>,
    pub nodes: Vec<GltfNode>,
    pub meshes: Vec<GltfMesh>,
    pub materials: Vec<GltfMaterial>,
    pub accessors: Vec<GltfAccessor>,
    pub buffer_views: Vec<GltfBufferView>,
    pub buffers: Vec<GltfBuffer>,
}

pub struct MeshData {
    pub positions: Vec<[f32; 3]>,
    pub normals: Vec<[f32; 3]>,
    pub uvs: Vec<[f32; 2]>,
    pub indices: Vec<u32>,
}

pub fn generate_uv_sphere(rings: u32, sectors: u32, radius: f32) -> MeshData {
    let mut positions = Vec::new();
    let mut normals = Vec::new();
    let mut uvs = Vec::new();
    let mut indices = Vec::new();

    for r in 0..=rings {
        let v = r as f32 / rings as f32;
        let phi = v * core::f32::consts::PI;
        let (sp, cp) = (libm::sinf(phi), libm::cosf(phi));
        for s in 0..=sectors {
            let u = s as f32 / sectors as f32;
            let theta = u * core::f32::consts::TAU;
            let (st, ct) = (libm::sinf(theta), libm::cosf(theta));
            let n = Vec3::new(ct * sp, cp, st * sp).normalize();
            let p = n * radius;
            positions.push([p.x, p.y, p.z]);
            normals.push([n.x, n.y, n.z]);
            uvs.push([u, v]);
        }
    }

    let stride = sectors + 1;
    for r in 0..rings {
        for s in 0..sectors {
            let i0 = r * stride + s;
            let i1 = i0 + 1;
            let i2 = (r + 1) * stride + s;
            let i3 = i2 + 1;
            indices.extend_from_slice(&[i0, i2, i1, i1, i2, i3]);
        }
    }

    MeshData {
        positions,
        normals,
        uvs,
        indices,
    }
}

pub fn generate_torus(major_segs: u32, minor_segs: u32, major_r: f32, minor_r: f32) -> MeshData {
    let mut positions = Vec::new();
    let mut normals = Vec::new();
    let mut uvs = Vec::new();
    let mut indices = Vec::new();

    for i in 0..=major_segs {
        let u = i as f32 / major_segs as f32;
        let a = u * core::f32::consts::TAU;
        let (sa, ca) = (libm::sinf(a), libm::cosf(a));
        let center = Vec3::new(ca * major_r, 0.0, sa * major_r);

        for j in 0..=minor_segs {
            let v = j as f32 / minor_segs as f32;
            let b = v * core::f32::consts::TAU;
            let (sb, cb) = (libm::sinf(b), libm::cosf(b));
            let dir = Vec3::new(ca * cb, sb, sa * cb).normalize();
            let pos = center + dir * minor_r;
            let uv = Vec2::new(u, v);
            positions.push([pos.x, pos.y, pos.z]);
            normals.push([dir.x, dir.y, dir.z]);
            uvs.push([uv.x, uv.y]);
        }
    }

    let stride = minor_segs + 1;
    for i in 0..major_segs {
        for j in 0..minor_segs {
            let a = i * stride + j;
            let b = (i + 1) * stride + j;
            let c = a + 1;
            let d = b + 1;
            indices.extend_from_slice(&[a, b, c, c, b, d]);
        }
    }

    MeshData {
        positions,
        normals,
        uvs,
        indices,
    }
}

pub fn compute_bounds(positions: &[[f32; 3]]) -> ([f32; 3], [f32; 3]) {
    let mut mn = Vec3::splat(f32::INFINITY);
    let mut mx = Vec3::splat(f32::NEG_INFINITY);
    for p in positions {
        let v = Vec3::from_array(*p);
        mn = mn.min(v);
        mx = mx.max(v);
    }
    (mn.to_array(), mx.to_array())
}

fn append_aligned_4(bin: &mut Vec<u8>, bytes: &[u8]) -> (u32, u32) {
    while (bin.len() & 3) != 0 {
        bin.push(0);
    }
    let off = bin.len() as u32;
    let len = bytes.len() as u32;
    let start = bin.len();
    bin.resize(start + bytes.len(), 0);
    bin[start..start + bytes.len()].copy_from_slice(bytes);
    while (bin.len() & 3) != 0 {
        bin.push(0);
    }
    (off, len)
}

pub fn build_scene_and_bin(seed: u32) -> (GltfRoot, Vec<u8>) {
    let sphere = generate_uv_sphere(16 + (seed & 3) * 4, 24, 0.85 + (seed as f32) * 0.05);
    let torus = generate_torus(24, 14, 1.45, 0.32);

    let mut bin = Vec::with_capacity(65536);
    let mut buffer_views = Vec::new();
    let mut accessors = Vec::new();
    let mut meshes = Vec::new();

    for (idx, (mesh_name, mesh)) in [("CoreSphere", &sphere), ("OrbitalRing", &torus)]
        .iter()
        .enumerate()
    {
        let (pos_off, pos_len) = append_aligned_4(&mut bin, cast_slice(&mesh.positions));
        let (nrm_off, nrm_len) = append_aligned_4(&mut bin, cast_slice(&mesh.normals));
        let (uv_off, uv_len) = append_aligned_4(&mut bin, cast_slice(&mesh.uvs));
        let (idx_off, idx_len) = append_aligned_4(&mut bin, cast_slice(&mesh.indices));

        let bv_base = buffer_views.len() as u32;
        buffer_views.push(GltfBufferView {
            buffer: 0,
            byte_offset: pos_off,
            byte_length: pos_len,
            target: Some(34962),
        });
        buffer_views.push(GltfBufferView {
            buffer: 0,
            byte_offset: nrm_off,
            byte_length: nrm_len,
            target: Some(34962),
        });
        buffer_views.push(GltfBufferView {
            buffer: 0,
            byte_offset: uv_off,
            byte_length: uv_len,
            target: Some(34962),
        });
        buffer_views.push(GltfBufferView {
            buffer: 0,
            byte_offset: idx_off,
            byte_length: idx_len,
            target: Some(34963),
        });

        let (mn, mx) = compute_bounds(&mesh.positions);
        let acc_base = accessors.len() as u32;
        accessors.push(GltfAccessor {
            buffer_view: bv_base,
            byte_offset: 0,
            component_type: 5126, // FLOAT
            count: mesh.positions.len() as u32,
            accessor_type: String::from("VEC3"),
            min: Some(mn.to_vec()),
            max: Some(mx.to_vec()),
        });
        accessors.push(GltfAccessor {
            buffer_view: bv_base + 1,
            byte_offset: 0,
            component_type: 5126,
            count: mesh.normals.len() as u32,
            accessor_type: String::from("VEC3"),
            min: None,
            max: None,
        });
        accessors.push(GltfAccessor {
            buffer_view: bv_base + 2,
            byte_offset: 0,
            component_type: 5126,
            count: mesh.uvs.len() as u32,
            accessor_type: String::from("VEC2"),
            min: None,
            max: None,
        });
        accessors.push(GltfAccessor {
            buffer_view: bv_base + 3,
            byte_offset: 0,
            component_type: 5125, // UNSIGNED_INT
            count: mesh.indices.len() as u32,
            accessor_type: String::from("SCALAR"),
            min: None,
            max: None,
        });

        let mut attrs = BTreeMap::new();
        attrs.insert(String::from("POSITION"), acc_base);
        attrs.insert(String::from("NORMAL"), acc_base + 1);
        attrs.insert(String::from("TEXCOORD_0"), acc_base + 2);

        meshes.push(GltfMesh {
            name: String::from(*mesh_name),
            primitives: alloc::vec![GltfPrimitive {
                attributes: attrs,
                indices: acc_base + 3,
                material: idx as u32,
                mode: 4, // TRIANGLES
            }],
        });
    }

    let q_tilt = Quat::from_euler(
        glam::EulerRot::YXZ,
        0.35 + (seed as f32) * 0.1,
        0.42,
        -0.18,
    );
    let _xform = Mat4::from_rotation_translation(q_tilt, Vec3::new(0.0, 0.25, 0.0));

    let root = GltfRoot {
        asset: GltfAsset {
            version: String::from("2.0"),
            generator: String::from("glorp-gltf-glb-chunk-pack/1.0"),
        },
        scene: 0,
        scenes: alloc::vec![GltfScene {
            name: String::from("MainScene"),
            nodes: alloc::vec![0],
        }],
        nodes: alloc::vec![
            GltfNode {
                name: String::from("RootRig"),
                mesh: None,
                children: Some(alloc::vec![1, 2]),
                translation: Some([0.0, 0.25, 0.0]),
                rotation: Some([q_tilt.x, q_tilt.y, q_tilt.z, q_tilt.w]),
                scale: Some([1.0, 1.0, 1.0]),
            },
            GltfNode {
                name: String::from("CoreSphereNode"),
                mesh: Some(0),
                children: None,
                translation: None,
                rotation: None,
                scale: None,
            },
            GltfNode {
                name: String::from("OrbitalRingNode"),
                mesh: Some(1),
                children: None,
                translation: Some([0.0, 0.0, 0.0]),
                rotation: Some([0.0, 0.0, 0.0, 1.0]),
                scale: Some([1.05, 1.05, 1.05]),
            },
        ],
        meshes,
        materials: alloc::vec![
            GltfMaterial {
                name: String::from("AnodizedCobalt"),
                pbr_metallic_roughness: GltfPbrMetallicRoughness {
                    base_color_factor: [0.18, 0.48, 0.88, 1.0],
                    metallic_factor: 0.85,
                    roughness_factor: 0.24,
                },
                double_sided: false,
            },
            GltfMaterial {
                name: String::from("BrushedGold"),
                pbr_metallic_roughness: GltfPbrMetallicRoughness {
                    base_color_factor: [0.92, 0.72, 0.26, 1.0],
                    metallic_factor: 0.94,
                    roughness_factor: 0.19,
                },
                double_sided: true,
            },
        ],
        accessors,
        buffer_views,
        buffers: alloc::vec![GltfBuffer {
            byte_length: bin.len() as u32,
        }],
    };

    (root, bin)
}
