pub struct TearResult {
  id : Int
  cohesive_inserted : Int
  fully_torn : Int
  final_vertices : Int
  components : Int
  mean_damage : Double
  elastic_energy : Double
  kinetic_energy : Double
  pos_checksum : Double
}

fn count_cloth_components(mesh : ClothMesh) -> Int {
  let n = mesh.verts.length()
  let adj : Array[Array[Int]] = Array::makei(n, fn(_) { [] })
  for ti = 0; ti < mesh.tris.length(); ti = ti + 1 {
    let t = mesh.tris[ti]
    adj[t.v0].push(t.v1)
    adj[t.v1].push(t.v0)
    adj[t.v1].push(t.v2)
    adj[t.v2].push(t.v1)
    adj[t.v2].push(t.v0)
    adj[t.v0].push(t.v2)
  }
  for ci = 0; ci < mesh.cohesive_elems.length(); ci = ci + 1 {
    let ce = mesh.cohesive_elems[ci]
    if ce.active {
      adj[ce.l0].push(ce.r0)
      adj[ce.r0].push(ce.l0)
      adj[ce.l1].push(ce.r1)
      adj[ce.r1].push(ce.l1)
    }
  }

  let visited : Array[Bool] = Array::make(n, false)
  let queue : @deque.Deque[Int] = @deque.from_array([])
  let mut comps = 0
  for i = 0; i < n; i = i + 1 {
    if !visited[i] {
      comps = comps + 1
      visited[i] = true
      queue.push_back(i)
      while !queue.is_empty() {
        match queue.pop_front() {
          Some(u) => {
            let nbrs = adj[u]
            for j = 0; j < nbrs.length(); j = j + 1 {
              let v = nbrs[j]
              if !visited[v] {
                visited[v] = true
                queue.push_back(v)
              }
            }
          }
          None => break
        }
      }
    }
  }
  comps
}

pub fn summarize_tear(
  id : Int,
  mesh : ClothMesh,
  elastic_energy : Double,
) -> TearResult {
  let mut kinetic = 0.0
  let mut pos_sum = 0.0
  for i = 0; i < mesh.verts.length(); i = i + 1 {
    let v = mesh.verts[i]
    if !v.pinned && v.inv_mass > 0.0 {
      kinetic = kinetic + 0.5 * v.vel.norm2() / v.inv_mass
    }
    pos_sum = pos_sum + v.pos.x * 0.41 + v.pos.y * 0.67 + v.pos.z * 0.89
  }
  let mut dmg_sum = 0.0
  for i = 0; i < mesh.cohesive_elems.length(); i = i + 1 {
    dmg_sum = dmg_sum + mesh.cohesive_elems[i].damage
  }
  let mean_damage = if mesh.cohesive_elems.is_empty() {
    0.0
  } else {
    dmg_sum / mesh.cohesive_elems.length().to_double()
  }

  {
    id,
    cohesive_inserted: mesh.cohesive_inserted,
    fully_torn: mesh.fully_torn,
    final_vertices: mesh.verts.length(),
    components: count_cloth_components(mesh),
    mean_damage,
    elastic_energy,
    kinetic_energy: kinetic,
    pos_checksum: pos_sum,
  }
}
