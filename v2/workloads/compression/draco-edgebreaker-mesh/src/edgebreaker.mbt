/// Rossignac Edgebreaker CLERS connectivity encoder/decoder with active
/// boundary loop reconstruction and parallelogram vertex-position prediction.

pub struct EncodedMesh {
  num_verts : Int
  num_tris : Int
  clers_bytes : Array[Byte]
  clers_bits : Int
  op_counts : FixedArray[Int] // C, L, E, R, S counts
  residual_bytes : Array[Byte]
}

fn emit_residual(buf : Array[Byte], actual : QuantVert, pred : QuantVert) -> Unit {
  write_varint(buf, zigzag_encode(actual.x - pred.x))
  write_varint(buf, zigzag_encode(actual.y - pred.y))
  write_varint(buf, zigzag_encode(actual.z - pred.z))
}

fn read_residual(
  buf : Array[Byte],
  pos_ref : FixedArray[Int],
  pred : QuantVert,
) -> QuantVert {
  let dx = zigzag_decode(read_varint(buf, pos_ref))
  let dy = zigzag_decode(read_varint(buf, pos_ref))
  let dz = zigzag_decode(read_varint(buf, pos_ref))
  { x: pred.x + dx, y: pred.y + dy, z: pred.z + dz }
}

/// Encode mesh connectivity (CLERS) and parallelogram-predicted vertex residuals.
pub fn edgebreaker_encode(mesh : CornerTable, seed_corner : Int) -> EncodedMesh {
  let visited_tri = FixedArray::make(mesh.num_tris, false)
  let visited_vert = FixedArray::make(mesh.num_verts, false)
  let clers_writer = BitWriter::new()
  let residual_bytes : Array[Byte] = []
  let op_counts = FixedArray::make(5, 0)

  let t0 = tri_of(seed_corner)
  visited_tri[t0] = true

  // Initial seed triangle vertices in order: V[next], V[prev], V[seed]
  let c_next = next_c(seed_corner)
  let c_prev = prev_c(seed_corner)
  let v_a = mesh.v_table[c_next]
  let v_b = mesh.v_table[c_prev]
  let v_c = mesh.v_table[seed_corner]
  visited_vert[v_a] = true
  visited_vert[v_b] = true
  visited_vert[v_c] = true

  let zero_v : QuantVert = { x: 0, y: 0, z: 0 }
  let p_a = mesh.positions[v_a]
  let p_b = mesh.positions[v_b]
  let p_c = mesh.positions[v_c]
  emit_residual(residual_bytes, p_a, zero_v)
  emit_residual(residual_bytes, p_b, p_a)
  emit_residual(residual_bytes, p_c, p_b)

  fn compress(gate_corner : Int) -> Unit {
    let mut g = gate_corner
    while true {
      let c = mesh.o_table[g]
      let t = tri_of(c)
      if visited_tri[t] {
        return
      }
      visited_tri[t] = true

      let tip_v = mesh.v_table[c]
      let n = next_c(c)
      let p = prev_c(c)
      let opp_p = mesh.o_table[p]
      let opp_n = mesh.o_table[n]

      if !visited_vert[tip_v] {
        // C: unvisited apex vertex -> parallelogram prediction across gate
        visited_vert[tip_v] = true
        clers_writer.write_clers(OpC)
        op_counts[0] = op_counts[0] + 1

        let pn = mesh.positions[mesh.v_table[n]]
        let pp = mesh.positions[mesh.v_table[p]]
        let pg = mesh.positions[mesh.v_table[g]]
        let pred : QuantVert = {
          x: pn.x + pp.x - pg.x,
          y: pn.y + pp.y - pg.y,
          z: pn.z + pp.z - pg.z,
        }
        emit_residual(residual_bytes, mesh.positions[tip_v], pred)
        g = p
      } else {
        let right_vis = visited_tri[tri_of(opp_p)]
        let left_vis = visited_tri[tri_of(opp_n)]
        if right_vis && left_vis {
          // E: End of active branch
          clers_writer.write_clers(OpE)
          op_counts[2] = op_counts[2] + 1
          return
        } else if right_vis {
          // R: Right neighbor visited -> continue left across opp(n)
          clers_writer.write_clers(OpR)
          op_counts[3] = op_counts[3] + 1
          g = n
        } else if left_vis {
          // L: Left neighbor visited -> continue right across opp(p)
          clers_writer.write_clers(OpL)
          op_counts[1] = op_counts[1] + 1
          g = p
        } else {
          // S: Split -> recurse on right branch (p) first, then loop on left (n)
          clers_writer.write_clers(OpS)
          op_counts[4] = op_counts[4] + 1
          compress(p)
          g = n
        }
      }
    }
  }

  compress(seed_corner)
  let (clers_bytes, clers_bits) = clers_writer.finish()
  {
    num_verts: mesh.num_verts,
    num_tris: mesh.num_tris,
    clers_bytes,
    clers_bits,
    op_counts,
    residual_bytes,
  }
}

priv struct BoundaryNode {
  corner : Int
  start_v : Int
  end_v : Int
  mut prev : Int
  mut next : Int
}

fn op_edge_delta(op : ClersOp) -> Int {
  match op {
    OpC => 1
    OpL => -1
    OpR => -1
    OpE => -3
    OpS => 1
  }
}

/// Compute the number of existing boundary edges consumed by a split's right
/// subtree starting at `op_idx`, using the net boundary-length invariant.
fn split_right_offset(ops : Array[ClersOp], start_op_idx : Int) -> Int {
  let mut open = 1
  let mut delta_sum = 0
  let mut idx = start_op_idx
  while open > 0 {
    let op = ops[idx]
    idx = idx + 1
    delta_sum = delta_sum + op_edge_delta(op)
    match op {
      OpS => open = open + 1
      OpE => open = open - 1
      _ => ()
    }
  }
  -(1 + delta_sum)
}

/// Decode Edgebreaker CLERS stream and parallelogram residuals back into a CornerTable.
pub fn edgebreaker_decode(enc : EncodedMesh) -> CornerTable {
  let ops : Array[ClersOp] = []
  let reader = BitReader::new(enc.clers_bytes)
  let num_ops = enc.num_tris - 1
  for _i = 0; _i < num_ops; _i = _i + 1 {
    ops.push(reader.read_clers())
  }

  let res_pos = FixedArray::make(1, 0)
  let zero_v : QuantVert = { x: 0, y: 0, z: 0 }
  let positions : Array[QuantVert] = []
  let pa = read_residual(enc.residual_bytes, res_pos, zero_v)
  let pb = read_residual(enc.residual_bytes, res_pos, pa)
  let pc = read_residual(enc.residual_bytes, res_pos, pb)
  positions.push(pa) // vert 0
  positions.push(pb) // vert 1
  positions.push(pc) // vert 2

  let num_corners = enc.num_tris * 3
  let v_table = FixedArray::make(num_corners, 0)
  let o_table = FixedArray::make(num_corners, -1)

  // Seed triangle 0: corner 0 -> vert 2 (c), corner 1 -> vert 0 (a), corner 2 -> vert 1 (b)
  // Edge opposite corner 0 is a->b (1->2), opposite corner 1 is b->c (2->0), opposite corner 2 is c->a (0->1)
  v_table[0] = 2
  v_table[1] = 0
  v_table[2] = 1

  let nodes : Array[BoundaryNode] = []
  nodes.push({ corner: 0, start_v: 0, end_v: 1, prev: 2, next: 1 })
  nodes.push({ corner: 1, start_v: 1, end_v: 2, prev: 0, next: 2 })
  nodes.push({ corner: 2, start_v: 2, end_v: 0, prev: 1, next: 0 })

  fn add_node(corner : Int, start_v : Int, end_v : Int) -> Int {
    let id = nodes.length()
    nodes.push({ corner, start_v, end_v, prev: -1, next: -1 })
    id
  }

  fn glue(c0 : Int, c1 : Int) -> Unit {
    o_table[c0] = c1
    o_table[c1] = c0
  }

  let mut next_tri = 1
  let mut op_cursor = 0

  fn decompress(start_gate : Int) -> Unit {
    let mut gate = start_gate
    while op_cursor < ops.length() {
      let op = ops[op_cursor]
      op_cursor = op_cursor + 1

      let g_node = nodes[gate]
      let g_corner = g_node.corner
      let va = g_node.start_v
      let vb = g_node.end_v

      let t = next_tri
      next_tri = next_tri + 1
      let c = t * 3
      let n = c + 1
      let p = c + 2

      // Glue new triangle's base edge (n->p = vb->va) to gate edge (va->vb)
      glue(c, g_corner)
      v_table[n] = vb
      v_table[p] = va

      match op {
        OpC => {
          let pn = positions[vb]
          let pp = positions[va]
          let pg = positions[v_table[g_corner]]
          let pred : QuantVert = {
            x: pn.x + pp.x - pg.x,
            y: pn.y + pp.y - pg.y,
            z: pn.z + pp.z - pg.z,
          }
          let tip_pos = read_residual(enc.residual_bytes, res_pos, pred)
          let tip_v = positions.length()
          positions.push(tip_pos)
          v_table[c] = tip_v

          // Replace gate with b_left (n: va->tip) and b_right (p: tip->vb)
          let b_left = add_node(n, va, tip_v)
          let b_right = add_node(p, tip_v, vb)
          let g_prev = g_node.prev
          let g_next = g_node.next
          nodes[g_prev].next = b_left
          nodes[b_left].prev = g_prev
          nodes[b_left].next = b_right
          nodes[b_right].prev = b_left
          nodes[b_right].next = g_next
          nodes[g_next].prev = b_right

          gate = b_right
        }
        OpR => {
          let g_prev = g_node.prev
          let g_next = g_node.next
          let r_node = nodes[g_next]
          let tip_v = r_node.end_v
          v_table[c] = tip_v
          glue(p, r_node.corner)

          // Replace gate + g_next with b_left (n: va->tip)
          let b_left = add_node(n, va, tip_v)
          let after_r = r_node.next
          nodes[g_prev].next = b_left
          nodes[b_left].prev = g_prev
          nodes[b_left].next = after_r
          nodes[after_r].prev = b_left

          gate = b_left
        }
        OpL => {
          let g_prev = g_node.prev
          let g_next = g_node.next
          let l_node = nodes[g_prev]
          let tip_v = l_node.start_v
          v_table[c] = tip_v
          glue(n, l_node.corner)

          // Replace g_prev + gate with b_right (p: tip->vb)
          let b_right = add_node(p, tip_v, vb)
          let before_l = l_node.prev
          nodes[before_l].next = b_right
          nodes[b_right].prev = before_l
          nodes[b_right].next = g_next
          nodes[g_next].prev = b_right

          gate = b_right
        }
        OpE => {
          let g_prev = g_node.prev
          let g_next = g_node.next
          let l_node = nodes[g_prev]
          let r_node = nodes[g_next]
          let tip_v = r_node.end_v
          v_table[c] = tip_v
          glue(n, l_node.corner)
          glue(p, r_node.corner)
          return
        }
        OpS => {
          let offset = split_right_offset(ops, op_cursor)
          let mut split_node = g_node.next
          for _k = 0; _k < offset; _k = _k + 1 {
            split_node = nodes[split_node].next
          }
          let tip_v = nodes[split_node].start_v
          v_table[c] = tip_v

          let b_left = add_node(n, va, tip_v)
          let b_right = add_node(p, tip_v, vb)

          let g_prev = g_node.prev
          let g_next = g_node.next
          let s_prev = nodes[split_node].prev

          // Loop 1 (left): ... -> g_prev -> b_left -> split_node -> ...
          nodes[g_prev].next = b_left
          nodes[b_left].prev = g_prev
          nodes[b_left].next = split_node
          nodes[split_node].prev = b_left

          // Loop 2 (right): b_right -> g_next -> ... -> s_prev -> b_right
          nodes[b_right].next = g_next
          nodes[g_next].prev = b_right
          nodes[s_prev].next = b_right
          nodes[b_right].prev = s_prev

          decompress(b_right)
          gate = b_left
        }
      }
    }
  }

  decompress(0)
  {
    num_verts: positions.length(),
    num_tris: enc.num_tris,
    positions,
    v_table,
    o_table,
  }
}
