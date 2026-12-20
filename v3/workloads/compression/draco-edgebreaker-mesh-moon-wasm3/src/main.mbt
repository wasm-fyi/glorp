fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn pack_vert_key(v : QuantVert) -> UInt64 {
  let x = (v.x + 65536).to_uint64() & 0x1FFFFUL
  let y = (v.y + 65536).to_uint64() & 0x1FFFFUL
  let z = (v.z + 65536).to_uint64() & 0x1FFFFUL
  (x << 34) | (y << 17) | z
}

/// Canonicalize a triangle's 3 vertices (by cyclic rotation starting at min key)
/// so isomorphic decoded meshes can be verified deterministically.
fn tri_signature(mesh : CornerTable, t : Int) -> (UInt64, UInt64, UInt64) {
  let k0 = pack_vert_key(mesh.positions[mesh.v_table[t * 3 + 0]])
  let k1 = pack_vert_key(mesh.positions[mesh.v_table[t * 3 + 1]])
  let k2 = pack_vert_key(mesh.positions[mesh.v_table[t * 3 + 2]])
  if k0 <= k1 && k0 <= k2 {
    (k0, k1, k2)
  } else if k1 <= k0 && k1 <= k2 {
    (k1, k2, k0)
  } else {
    (k2, k0, k1)
  }
}

fn tri_sig_hash(sig : (UInt64, UInt64, UInt64)) -> UInt64 {
  let (a, b, c) = sig
  let mut h = 14695981039346656037UL
  h = fnv1a_u64(h, a)
  h = fnv1a_u64(h, b)
  h = fnv1a_u64(h, c)
  h
}

pub fn benchmark() -> UInt64 {
  let meshes : Array[CornerTable] = [
    build_geodesic_icosphere(3, 0.18, 14), // 642 verts, 1280 tris
    build_cubesphere_mesh(7, 14), // 296 verts, 588 tris
    build_geodesic_icosphere(2, 0.25, 13), // 162 verts, 320 tris
  ]

  let mut hash = 14695981039346656037UL

  for m = 0; m < meshes.length(); m = m + 1 {
    let orig = meshes[m]
    if !orig.verify_manifold() {
      return 0xDEAD0000UL | m.to_uint64()
    }

    let enc = edgebreaker_encode(orig, 0)
    let dec = edgebreaker_decode(enc)

    if !dec.verify_manifold() {
      return 0xDEAD1000UL | m.to_uint64()
    }
    if dec.num_verts != orig.num_verts || dec.num_tris != orig.num_tris {
      return 0xDEAD2000UL | m.to_uint64()
    }

    // Verify triangle-set isomorphism (orientation + exact quantized positions)
    let mut orig_xor = 0UL
    let mut dec_xor = 0UL
    let mut orig_sum = 0UL
    let mut dec_sum = 0UL
    for t = 0; t < orig.num_tris; t = t + 1 {
      let ho = tri_sig_hash(tri_signature(orig, t))
      let hd = tri_sig_hash(tri_signature(dec, t))
      orig_xor = orig_xor ^ ho
      dec_xor = dec_xor ^ hd
      orig_sum = orig_sum + ho
      dec_sum = dec_sum + hd
    }
    if orig_xor != dec_xor || orig_sum != dec_sum {
      return 0xDEAD3000UL | m.to_uint64()
    }

    hash = fnv1a_u64(hash, enc.clers_bits.to_uint64())
    hash = fnv1a_u64(hash, enc.residual_bytes.length().to_uint64())
    for k = 0; k < 5; k = k + 1 {
      hash = fnv1a_u64(hash, enc.op_counts[k].to_uint64())
    }
    for i = 0; i < enc.clers_bytes.length(); i = i + 1 {
      hash = fnv1a_u64(hash, enc.clers_bytes[i].to_uint64())
    }
    for i = 0; i < enc.residual_bytes.length(); i = i + 1 {
      hash = fnv1a_u64(hash, enc.residual_bytes[i].to_uint64())
    }
    hash = fnv1a_u64(hash, dec_xor)
    hash = fnv1a_u64(hash, dec_sum)
  }

  hash
}
