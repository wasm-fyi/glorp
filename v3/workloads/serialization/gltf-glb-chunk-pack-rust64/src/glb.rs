use alloc::vec::Vec;
use bytemuck::cast_slice;
use crc32fast::Hasher;

use crate::arena::align_up;
use crate::gltf_schema::{compute_bounds, GltfRoot};

pub const GLB_MAGIC: u32 = 0x4654_6C67; // "glTF"
pub const GLB_VERSION: u32 = 2;
pub const CHUNK_JSON: u32 = 0x4E4F_534A; // "JSON"
pub const CHUNK_BIN: u32 = 0x004E_4942; // "BIN\0"

#[inline(never)]
pub fn pack_glb(json_bytes: &[u8], bin_bytes: &[u8]) -> (Vec<u8>, usize, usize) {
    let json_padded_len = align_up(json_bytes.len(), 4);
    let bin_padded_len = align_up(bin_bytes.len(), 4);
    let total_len = 12 + 8 + json_padded_len + 8 + bin_padded_len;

    let mut out = Vec::with_capacity(total_len);
    out.resize(total_len, 0);

    // 12-byte GLB header
    out[0..4].copy_from_slice(&GLB_MAGIC.to_le_bytes());
    out[4..8].copy_from_slice(&GLB_VERSION.to_le_bytes());
    out[8..12].copy_from_slice(&(total_len as u32).to_le_bytes());

    // Chunk 0: JSON padded with ASCII spaces (0x20)
    let mut off = 12;
    out[off..off + 4].copy_from_slice(&(json_padded_len as u32).to_le_bytes());
    out[off + 4..off + 8].copy_from_slice(&CHUNK_JSON.to_le_bytes());
    off += 8;
    out[off..off + json_bytes.len()].copy_from_slice(json_bytes);
    if json_padded_len > json_bytes.len() {
        out[off + json_bytes.len()..off + json_padded_len].fill(0x20);
    }
    off += json_padded_len;

    // Chunk 1: BIN padded with zeros (0x00)
    out[off..off + 4].copy_from_slice(&(bin_padded_len as u32).to_le_bytes());
    out[off + 4..off + 8].copy_from_slice(&CHUNK_BIN.to_le_bytes());
    off += 8;
    out[off..off + bin_bytes.len()].copy_from_slice(bin_bytes);
    if bin_padded_len > bin_bytes.len() {
        out[off + bin_bytes.len()..off + bin_padded_len].fill(0x00);
    }

    (out, json_padded_len, bin_padded_len)
}

#[inline(never)]
pub fn read_glb_header(glb: &[u8]) -> Option<(u32, u32, u32)> {
    if glb.len() < 20 {
        return None;
    }
    let magic = u32::from_le_bytes(glb[0..4].try_into().ok()?);
    let version = u32::from_le_bytes(glb[4..8].try_into().ok()?);
    let total_len = u32::from_le_bytes(glb[8..12].try_into().ok()?);
    Some((magic, version, total_len))
}

#[inline(never)]
pub fn read_chunk_header(glb: &[u8], offset: usize) -> Option<(u32, u32, usize)> {
    if offset + 8 > glb.len() {
        return None;
    }
    let chunk_len = u32::from_le_bytes(glb[offset..offset + 4].try_into().ok()?);
    let chunk_type = u32::from_le_bytes(glb[offset + 4..offset + 8].try_into().ok()?);
    let data_start = offset + 8;
    let data_end = data_start.checked_add(chunk_len as usize)?;
    if data_end > glb.len() {
        return None;
    }
    Some((chunk_len, chunk_type, data_end))
}

fn component_byte_size(component_type: u32) -> Option<usize> {
    match component_type {
        5120 | 5121 => Some(1),
        5122 | 5123 => Some(2),
        5125 | 5126 => Some(4),
        _ => None,
    }
}

fn accessor_components(ty: &str) -> Option<usize> {
    match ty {
        "SCALAR" => Some(1),
        "VEC2" => Some(2),
        "VEC3" => Some(3),
        "VEC4" | "MAT2" => Some(4),
        "MAT3" => Some(9),
        "MAT4" => Some(16),
        _ => None,
    }
}

pub fn unpack_and_validate_glb(glb: &[u8]) -> Option<u64> {
    let (magic, version, total_len) = read_glb_header(glb)?;
    if magic != GLB_MAGIC || version != GLB_VERSION || total_len as usize != glb.len() {
        return None;
    }

    let (json_len, json_type, json_end) = read_chunk_header(glb, 12)?;
    if json_type != CHUNK_JSON || (json_len & 3) != 0 {
        return None;
    }
    let json_slice = &glb[20..json_end];

    let (bin_len, bin_type, bin_end) = read_chunk_header(glb, json_end)?;
    if bin_type != CHUNK_BIN || (bin_len & 3) != 0 || bin_end != glb.len() {
        return None;
    }
    let bin_slice = &glb[json_end + 8..bin_end];

    let root: GltfRoot = serde_json::from_slice(json_slice).ok()?;
    if root.asset.version != "2.0" || root.buffers.is_empty() {
        return None;
    }
    if root.buffers[0].byte_length as usize > bin_slice.len() {
        return None;
    }

    // Verify padding tail of BIN chunk is strictly zeroed.
    let declared_bin_len = root.buffers[0].byte_length as usize;
    for &b in &bin_slice[declared_bin_len..] {
        if b != 0 {
            return None;
        }
    }

    // Validate all bufferViews & accessors against BIN chunk.
    for bv in &root.buffer_views {
        if (bv.byte_offset & 3) != 0 {
            return None;
        }
        let end = (bv.byte_offset as usize).checked_add(bv.byte_length as usize)?;
        if end > declared_bin_len {
            return None;
        }
    }

    let mut pos_hash = 0u64;
    for acc in &root.accessors {
        let bv = root.buffer_views.get(acc.buffer_view as usize)?;
        let elem_bytes = component_byte_size(acc.component_type)? * accessor_components(&acc.accessor_type)?;
        let needed = (acc.byte_offset as usize).checked_add(elem_bytes * (acc.count as usize))?;
        if needed > bv.byte_length as usize {
            return None;
        }
        if acc.accessor_type == "VEC3" && acc.component_type == 5126 {
            if let (Some(mn), Some(mx)) = (&acc.min, &acc.max) {
                let start = bv.byte_offset as usize + acc.byte_offset as usize;
                let end = start + needed;
                let floats: &[f32] = cast_slice(&bin_slice[start..end]);
                let mut pts = Vec::with_capacity(acc.count as usize);
                for c in floats.chunks_exact(3) {
                    pts.push([c[0], c[1], c[2]]);
                }
                let (actual_min, actual_max) = compute_bounds(&pts);
                for k in 0..3 {
                    if (actual_min[k] - mn[k]).abs() > 1e-5 || (actual_max[k] - mx[k]).abs() > 1e-5 {
                        return None;
                    }
                    pos_hash = pos_hash.wrapping_mul(1099511628211) ^ (actual_min[k].to_bits() as u64);
                    pos_hash = pos_hash.wrapping_mul(1099511628211) ^ (actual_max[k].to_bits() as u64);
                }
            }
        }
    }

    let mut hasher = Hasher::new();
    hasher.update(glb);
    let crc = hasher.finalize() as u64;

    Some((crc << 32) ^ pos_hash ^ (root.meshes.len() as u64 * 0x9E37_79B9_7F4A_7C15))
}
