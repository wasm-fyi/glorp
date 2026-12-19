pub fn run_mode1_notched_rip() -> TearResult {
  let nx = 12
  let ny = 12
  let mesh = build_cloth_grid(nx, ny, 2.4, 2.4, 0.25, 3)
  let stride = nx + 1
  let top_pins : Array[Int] = []
  let bot_pins : Array[Int] = []
  for ix = 0; ix <= nx; ix = ix + 1 {
    let bi = ix
    let ti = ny * stride + ix
    mesh.verts[bi].pinned = true
    mesh.verts[bi].inv_mass = 0.0
    mesh.verts[ti].pinned = true
    mesh.verts[ti].inv_mass = 0.0
    bot_pins.push(bi)
    top_pins.push(ti)
  }

  let params : CohesiveParams = {
    young_modulus: 950.0,
    poisson: 0.28,
    thickness: 0.015,
    bending_stiffness: 1.5,
    sigma_crit: 140.0,
    delta_plateau: 0.03,
    delta_fail: 0.14,
    shear_beta: 0.6,
    damping: 0.025,
  }

  let dt = 0.0022
  let steps = 110
  let mut last_elastic = 0.0

  for step = 0; step < steps; step = step + 1 {
    for i = 0; i < mesh.verts.length(); i = i + 1 {
      mesh.verts[i].force = Vec3::zero()
    }
    // Pull top and bottom edges apart steadily
    for i = 0; i < top_pins.length(); i = i + 1 {
      let tv = mesh.verts[top_pins[i]]
      let bv = mesh.verts[bot_pins[i]]
      tv.pos = Vec3::new(tv.pos.x, tv.pos.y + 0.0048, tv.pos.z)
      bv.pos = Vec3::new(bv.pos.x, bv.pos.y - 0.0048, bv.pos.z)
    }

    last_elastic = evaluate_cst_membrane_forces(mesh, params)
    if step >= 8 {
      let _ = nucleate_cohesive_interfaces(mesh, params, 3)
    }
    let _ = evaluate_cohesive_tractions(mesh, params)

    let damp = 1.0 - params.damping
    for i = 0; i < mesh.verts.length(); i = i + 1 {
      let v = mesh.verts[i]
      if !v.pinned && v.inv_mass > 0.0 {
        v.vel = v.vel.add(v.force.scale(v.inv_mass * dt)).scale(damp)
        v.pos = v.pos.add(v.vel.scale(dt))
      }
    }
  }

  summarize_tear(1, mesh, last_elastic)
}

pub fn run_cross_shear_membrane() -> TearResult {
  let nx = 10
  let ny = 10
  let mesh = build_cloth_grid(nx, ny, 2.0, 2.0, 0.25, 2)
  let stride = nx + 1
  let left_pins : Array[Int] = []
  let right_pins : Array[Int] = []
  for iy = 0; iy <= ny; iy = iy + 1 {
    let li = iy * stride
    let ri = iy * stride + nx
    mesh.verts[li].pinned = true
    mesh.verts[li].inv_mass = 0.0
    mesh.verts[ri].pinned = true
    mesh.verts[ri].inv_mass = 0.0
    left_pins.push(li)
    right_pins.push(ri)
  }

  let params : CohesiveParams = {
    young_modulus: 1050.0,
    poisson: 0.30,
    thickness: 0.015,
    bending_stiffness: 1.8,
    sigma_crit: 155.0,
    delta_plateau: 0.025,
    delta_fail: 0.12,
    shear_beta: 0.75,
    damping: 0.025,
  }

  let dt = 0.0020
  let steps = 105
  let mut last_elastic = 0.0

  for step = 0; step < steps; step = step + 1 {
    for i = 0; i < mesh.verts.length(); i = i + 1 {
      mesh.verts[i].force = Vec3::zero()
    }
    for i = 0; i < left_pins.length(); i = i + 1 {
      let lv = mesh.verts[left_pins[i]]
      let rv = mesh.verts[right_pins[i]]
      lv.pos = Vec3::new(lv.pos.x - 0.0038, lv.pos.y - 0.0022, lv.pos.z)
      rv.pos = Vec3::new(rv.pos.x + 0.0038, rv.pos.y + 0.0022, rv.pos.z)
    }

    last_elastic = evaluate_cst_membrane_forces(mesh, params)
    if step >= 8 {
      let _ = nucleate_cohesive_interfaces(mesh, params, 3)
    }
    let _ = evaluate_cohesive_tractions(mesh, params)

    let damp = 1.0 - params.damping
    for i = 0; i < mesh.verts.length(); i = i + 1 {
      let v = mesh.verts[i]
      if !v.pinned && v.inv_mass > 0.0 {
        v.vel = v.vel.add(v.force.scale(v.inv_mass * dt)).scale(damp)
        v.pos = v.pos.add(v.vel.scale(dt))
      }
    }
  }

  summarize_tear(2, mesh, last_elastic)
}

pub fn run_impactor_drape_tear() -> TearResult {
  let nx = 12
  let ny = 10
  let mesh = build_cloth_grid(nx, ny, 2.4, 2.0, 0.22, 0)
  let stride = nx + 1
  // Pin perimeter frame
  for ix = 0; ix <= nx; ix = ix + 1 {
    mesh.verts[ix].pinned = true
    mesh.verts[ix].inv_mass = 0.0
    mesh.verts[ny * stride + ix].pinned = true
    mesh.verts[ny * stride + ix].inv_mass = 0.0
  }
  for iy = 0; iy <= ny; iy = iy + 1 {
    mesh.verts[iy * stride].pinned = true
    mesh.verts[iy * stride].inv_mass = 0.0
    mesh.verts[iy * stride + nx].pinned = true
    mesh.verts[iy * stride + nx].inv_mass = 0.0
  }

  let params : CohesiveParams = {
    young_modulus: 900.0,
    poisson: 0.25,
    thickness: 0.014,
    bending_stiffness: 1.2,
    sigma_crit: 120.0,
    delta_plateau: 0.025,
    delta_fail: 0.11,
    shear_beta: 0.65,
    damping: 0.02,
  }

  let dt = 0.0020
  let steps = 100
  let mut last_elastic = 0.0
  let mut ball_z = 0.45
  let ball_vz = -7.5
  let ball_r = 0.42

  for step = 0; step < steps; step = step + 1 {
    ball_z = ball_z + ball_vz * dt
    for i = 0; i < mesh.verts.length(); i = i + 1 {
      mesh.verts[i].force = Vec3::new(0.0, 0.0, -0.25)
    }

    last_elastic = evaluate_cst_membrane_forces(mesh, params)
    if step >= 6 {
      let _ = nucleate_cohesive_interfaces(mesh, params, 3)
    }
    let _ = evaluate_cohesive_tractions(mesh, params)

    let damp = 1.0 - params.damping
    let ball_c = Vec3::new(0.0, 0.0, ball_z)
    for i = 0; i < mesh.verts.length(); i = i + 1 {
      let v = mesh.verts[i]
      if !v.pinned && v.inv_mass > 0.0 {
        v.vel = v.vel.add(v.force.scale(v.inv_mass * dt)).scale(damp)
        v.pos = v.pos.add(v.vel.scale(dt))
        let diff = v.pos.sub(ball_c)
        let dist = diff.norm()
        if dist < ball_r && dist > 1.0e-8 {
          let n = diff.scale(1.0 / dist)
          v.pos = ball_c.add(n.scale(ball_r))
          let vn = v.vel.dot(n)
          if vn < ball_vz * n.z {
            v.vel = v.vel.add(n.scale(ball_vz * n.z - vn))
          }
        }
      }
    }
  }

  summarize_tear(3, mesh, last_elastic)
}
