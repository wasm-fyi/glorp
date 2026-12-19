// Doo-Sabin Dual Biquadratic Face-Averaging Subdivision

pub fn subdivide_doo_sabin(mesh : DSMesh) -> DSMesh raise DualTopologyError {
  let new_positions : Array[Vec3] = Array(capacity=mesh.corners.length())
  let two_pi = 2.0 * @math.PI

  // 1. Compute new dual corner vertex inside each face using Doo-Sabin weights
  for fi = 0; fi < mesh.faces.length(); fi = fi + 1 {
    let f = mesh.faces[fi]
    let n = f.corners.length()
    let nf = n.to_double()
    let denom = 4.0 * nf

    for i = 0; i < n; i = i + 1 {
      let mut acc = Vec3::new(0.0, 0.0, 0.0)
      for j = 0; j < n; j = j + 1 {
        let w = if i == j {
          (nf + 5.0) / denom
        } else {
          let ang = two_pi * (i - j).to_double() / nf
          (3.0 + 2.0 * @math.cos(ang)) / denom
        }
        acc = acc.add(f.corners[j].vert.pos.scale(w))
      }
      let vid = new_positions.length()
      new_positions.push(acc)
      f.corners[i].new_vid = vid
    }
  }

  let new_polys : Array[Array[Int]] = Array(
    capacity=mesh.faces.length() + mesh.corners.length() / 2 + mesh.verts.length(),
  )

  // 2. Emit F-faces (one n-gon per original face)
  for fi = 0; fi < mesh.faces.length(); fi = fi + 1 {
    let f = mesh.faces[fi]
    let poly : Array[Int] = Array(capacity=f.corners.length())
    for k = 0; k < f.corners.length(); k = k + 1 {
      poly.push(f.corners[k].new_vid)
    }
    new_polys.push(poly)
  }

  // 3. Emit E-faces (one quad per original undirected edge)
  for i = 0; i < mesh.corners.length(); i = i + 1 {
    let c0 = mesh.corners[i]
    let tw = c0.twin.unwrap()
    if c0.id < tw.id {
      let c0_nxt = c0.next.unwrap()
      let tw_nxt = tw.next.unwrap()
      new_polys.push([c0_nxt.new_vid, c0.new_vid, tw_nxt.new_vid, tw.new_vid])
    }
  }

  // 4. Emit V-faces (one k-gon per original vertex from its cyclic vertex-face incidence list)
  for vi = 0; vi < mesh.verts.length(); vi = vi + 1 {
    let v = mesh.verts[vi]
    let k = v.cyclic_corners.length()
    if k >= 3 {
      let poly : Array[Int] = Array(capacity=k)
      for j = 0; j < k; j = j + 1 {
        poly.push(v.cyclic_corners[j].new_vid)
      }
      new_polys.push(poly)
    }
  }

  DSMesh::from_polygons(new_positions, new_polys)
}

pub fn mesh_area_and_volume(mesh : DSMesh) -> (Double, Double) {
  let mut area = 0.0
  let mut vol6 = 0.0
  for fi = 0; fi < mesh.faces.length(); fi = fi + 1 {
    let cs = mesh.faces[fi].corners
    let p0 = cs[0].vert.pos
    for k = 1; k < cs.length() - 1; k = k + 1 {
      let p1 = cs[k].vert.pos
      let p2 = cs[k + 1].vert.pos
      area += 0.5 * p1.sub(p0).cross(p2.sub(p0)).norm()
      vol6 += p0.dot(p1.cross(p2))
    }
  }
  (area, vol6 / 6.0)
}
