// ============================================================================
// Featherstone O(n) Articulated Body Algorithm (ABA) + RK4 Integrator
// ============================================================================

fn compute_joint_torques_and_ext_forces(
  tree : KinematicTree,
  time : Double,
  drive_amp : Double,
) -> Unit {
  let n = tree.links.length()
  for i = 0; i < n; i = i + 1 {
    let l = tree.links[i]
    let target = l.q_target +
      drive_amp * @math.sin(time * 2.5 + i.to_double() * 0.17)
    l.tau = l.kp * (target - l.q) - l.kd * l.qd - l.damping * l.qd
  }
}

pub fn forward_dynamics_aba(
  tree : KinematicTree,
  time : Double,
  drive_amp : Double,
) -> Unit {
  compute_joint_torques_and_ext_forces(tree, time, drive_amp)
  let n = tree.links.length()
  let a0 = Vec6::new(Vec3::zero(), tree.gravity.neg())

  // Pass 1: Forward kinematics & bias velocity/force (root -> leaves)
  for i = 0; i < n; i = i + 1 {
    let l = tree.links[i]
    let x_j = l.joint_type.transform(l.q)
    let x_i = x_j.compose(l.x_tree)
    l.x_parent = x_i
    let s = l.joint_type.subspace()
    let v_j = s.scale(l.qd)

    if l.parent < 0 {
      l.x_world = x_i
      l.v = v_j
      l.c = Vec6::zero()
    } else {
      let p = tree.links[l.parent]
      l.x_world = x_i.compose(p.x_world)
      let v_parent = x_i.apply_motion(p.v)
      l.v = v_parent.add(v_j)
      l.c = l.v.cross_motion(v_j)
    }

    l.i_a = l.inertia.clone()
    let iv = l.inertia.mul_vec(l.v)
    let mut p_a = l.v.cross_force(iv)

    // World-frame ground contact penalty spring-damper if link COM drops below ground_y
    let p_world = l.x_world.e.transpose().mul_vec(Vec3::zero()).sub(
      l.x_world.e.transpose().mul_vec(l.x_world.r),
    )
    if p_world.y < tree.ground_y {
      let pen = tree.ground_y - p_world.y
      let v_world = l.x_world.e.transpose().mul_vec(l.v.v)
      let f_y = 650.0 * pen - 28.0 * v_world.y
      let f_world = Vec3::new(-18.0 * v_world.x, f_y, -18.0 * v_world.z)
      let f_local = l.x_world.e.mul_vec(f_world)
      let f_ext = Vec6::new(Vec3::zero(), f_local)
      p_a = p_a.sub(f_ext)
    }
    l.p_a = p_a
  }

  // Pass 2: Backward pass (leaves -> root) computing articulated inertia I^A and bias p^A
  for idx = n - 1; idx >= 0; idx = idx - 1 {
    let l = tree.links[idx]
    let s = l.joint_type.subspace()
    let u_vec = l.i_a.mul_vec(s)
    let d_raw = s.dot(u_vec)
    let d_val = if d_raw < 1.0e-9 { 1.0e-9 } else { d_raw }
    let u_bias = l.tau - s.dot(l.p_a)

    l.u_vec = u_vec
    l.d_val = d_val
    l.u_bias = u_bias

    if l.parent >= 0 {
      let i_a_prime = l.i_a.rank1_downdate(u_vec, d_val)
      let p_a_prime = l.p_a
        .add(i_a_prime.mul_vec(l.c))
        .add(u_vec.scale(u_bias / d_val))
      let i_parent_contrib = i_a_prime.transform_to_parent(l.x_parent)
      let p_parent_contrib = l.x_parent.apply_force_transpose(p_a_prime)
      let p = tree.links[l.parent]
      p.i_a.add_inplace(i_parent_contrib)
      p.p_a = p.p_a.add(p_parent_contrib)
    }
  }

  // Pass 3: Forward pass (root -> leaves) resolving spatial & generalized accelerations
  for i = 0; i < n; i = i + 1 {
    let l = tree.links[i]
    let s = l.joint_type.subspace()
    let a_parent = if l.parent < 0 { a0 } else { tree.links[l.parent].a }
    let a_prime = l.x_parent.apply_motion(a_parent).add(l.c)
    let qdd = (l.u_bias - l.u_vec.dot(a_prime)) / l.d_val
    l.qdd = qdd
    l.a = a_prime.add(s.scale(qdd))
  }
}

pub fn rk4_step(
  tree : KinematicTree,
  time : Double,
  dt : Double,
  drive_amp : Double,
) -> Unit {
  let n = tree.links.length()
  let q0 = Array::make(n, 0.0)
  let qd0 = Array::make(n, 0.0)
  let k1q = Array::make(n, 0.0)
  let k1v = Array::make(n, 0.0)
  let k2q = Array::make(n, 0.0)
  let k2v = Array::make(n, 0.0)
  let k3q = Array::make(n, 0.0)
  let k3v = Array::make(n, 0.0)
  let k4q = Array::make(n, 0.0)
  let k4v = Array::make(n, 0.0)

  for i = 0; i < n; i = i + 1 {
    q0[i] = tree.links[i].q
    qd0[i] = tree.links[i].qd
  }

  // Stage 1
  forward_dynamics_aba(tree, time, drive_amp)
  for i = 0; i < n; i = i + 1 {
    k1q[i] = tree.links[i].qd
    k1v[i] = tree.links[i].qdd
    tree.links[i].q = q0[i] + 0.5 * dt * k1q[i]
    tree.links[i].qd = qd0[i] + 0.5 * dt * k1v[i]
  }

  // Stage 2
  forward_dynamics_aba(tree, time + 0.5 * dt, drive_amp)
  for i = 0; i < n; i = i + 1 {
    k2q[i] = tree.links[i].qd
    k2v[i] = tree.links[i].qdd
    tree.links[i].q = q0[i] + 0.5 * dt * k2q[i]
    tree.links[i].qd = qd0[i] + 0.5 * dt * k2v[i]
  }

  // Stage 3
  forward_dynamics_aba(tree, time + 0.5 * dt, drive_amp)
  for i = 0; i < n; i = i + 1 {
    k3q[i] = tree.links[i].qd
    k3v[i] = tree.links[i].qdd
    tree.links[i].q = q0[i] + dt * k3q[i]
    tree.links[i].qd = qd0[i] + dt * k3v[i]
  }

  // Stage 4
  forward_dynamics_aba(tree, time + dt, drive_amp)
  for i = 0; i < n; i = i + 1 {
    k4q[i] = tree.links[i].qd
    k4v[i] = tree.links[i].qdd
    tree.links[i].q = q0[i] +
      (dt / 6.0) * (k1q[i] + 2.0 * k2q[i] + 2.0 * k3q[i] + k4q[i])
    tree.links[i].qd = qd0[i] +
      (dt / 6.0) * (k1v[i] + 2.0 * k2v[i] + 2.0 * k3v[i] + k4v[i])
  }
}

// Tail-recursive DFS energy & momentum accumulator across the GC link tree
fn dfs_energy_tail(
  tree : KinematicTree,
  queue : @deque.Deque[Int],
  ke_acc : Double,
  ang_acc : Double,
) -> (Double, Double) {
  match queue.pop_back() {
    None => (ke_acc, ang_acc)
    Some(idx) => {
      let l = tree.links[idx]
      let iv = l.inertia.mul_vec(l.v)
      let ke = 0.5 * l.v.dot(iv)
      let ang = iv.w.x + iv.w.y + iv.w.z
      let children = l.children
      for c = 0; c < children.length(); c = c + 1 {
        queue.push_back(children[c])
      }
      dfs_energy_tail(tree, queue, ke_acc + ke, ang_acc + ang)
    }
  }
}

pub fn compute_tree_energy_and_momentum(tree : KinematicTree) -> (Double, Double) {
  let queue : @deque.Deque[Int] = @deque.from_array([])
  if tree.links.length() > 0 {
    queue.push_back(0)
  }
  dfs_energy_tail(tree, queue, 0.0, 0.0)
}
