// ============================================================================
// GC Kinematic Link Tree & Scenario Builders (100-link Chain + Ragdoll)
// ============================================================================

pub enum JointType {
  RevoluteX
  RevoluteY
  RevoluteZ
  PrismaticZ
}

pub fn JointType::subspace(self : JointType) -> Vec6 {
  match self {
    RevoluteX => Vec6::new(Vec3::new(1.0, 0.0, 0.0), Vec3::zero())
    RevoluteY => Vec6::new(Vec3::new(0.0, 1.0, 0.0), Vec3::zero())
    RevoluteZ => Vec6::new(Vec3::new(0.0, 0.0, 1.0), Vec3::zero())
    PrismaticZ => Vec6::new(Vec3::zero(), Vec3::new(0.0, 0.0, 1.0))
  }
}

pub fn JointType::transform(self : JointType, q : Double) -> XTransform {
  match self {
    RevoluteX => XTransform::new(Mat3::rot_x(q), Vec3::zero())
    RevoluteY => XTransform::new(Mat3::rot_y(q), Vec3::zero())
    RevoluteZ => XTransform::new(Mat3::rot_z(q), Vec3::zero())
    PrismaticZ => XTransform::new(Mat3::identity(), Vec3::new(0.0, 0.0, q))
  }
}

pub struct LinkNode {
  id : Int
  parent : Int
  children : Array[Int]
  joint_type : JointType
  x_tree : XTransform
  inertia : Mat6
  mass : Double
  length : Double
  damping : Double
  kp : Double
  kd : Double
  mut q : Double
  mut qd : Double
  mut qdd : Double
  q_target : Double
  mut tau : Double
  // ABA per-step scratch fields
  mut x_parent : XTransform
  mut x_world : XTransform
  mut v : Vec6
  mut c : Vec6
  mut i_a : Mat6
  mut p_a : Vec6
  mut u_vec : Vec6
  mut d_val : Double
  mut u_bias : Double
  mut a : Vec6
}

pub struct KinematicTree {
  links : Array[LinkNode]
  gravity : Vec3
  ground_y : Double
}

pub fn KinematicTree::new(gravity : Vec3, ground_y : Double) -> KinematicTree {
  { links: [], gravity, ground_y }
}

pub fn KinematicTree::add_link(
  self : KinematicTree,
  parent : Int,
  joint_type : JointType,
  x_tree : XTransform,
  mass : Double,
  length : Double,
  com : Vec3,
  i_com : Vec3,
  damping : Double,
  kp : Double,
  kd : Double,
  q_init : Double,
  q_target : Double,
) -> Int {
  let id = self.links.length()
  let node : LinkNode = {
    id,
    parent,
    children: [],
    joint_type,
    x_tree,
    inertia: Mat6::rigid_body(mass, com, i_com),
    mass,
    length,
    damping,
    kp,
    kd,
    q: q_init,
    qd: 0.0,
    qdd: 0.0,
    q_target,
    tau: 0.0,
    x_parent: XTransform::identity(),
    x_world: XTransform::identity(),
    v: Vec6::zero(),
    c: Vec6::zero(),
    i_a: Mat6::zero(),
    p_a: Vec6::zero(),
    u_vec: Vec6::zero(),
    d_val: 1.0,
    u_bias: 0.0,
    a: Vec6::zero(),
  }
  self.links.push(node)
  if parent >= 0 {
    self.links[parent].children.push(id)
  }
  id
}

pub fn build_100_link_manipulator() -> KinematicTree {
  let tree = KinematicTree::new(Vec3::new(0.0, -9.81, 0.0), -12.0)
  let n_links = 100
  for i = 0; i < n_links; i = i + 1 {
    let parent = i - 1
    let jt = match i % 5 {
      0 => RevoluteZ
      1 => RevoluteY
      2 => RevoluteX
      3 => RevoluteZ
      _ => PrismaticZ
    }
    let seg_len = 0.22 + 0.04 * @math.sin(i.to_double() * 0.27)
    let r = if i == 0 {
      Vec3::new(0.0, 2.0, 0.0)
    } else {
      Vec3::new(seg_len, 0.0, 0.0)
    }
    let rot = if i % 4 == 0 {
      Mat3::rot_x(0.15)
    } else {
      Mat3::identity()
    }
    let mass = if i == n_links - 1 {
      1.8
    } else {
      0.35 + 0.15 * @math.cos(i.to_double() * 0.19)
    }
    let com = Vec3::new(seg_len * 0.5, 0.0, 0.0)
    let i_diag = mass * seg_len * seg_len / 12.0 + 0.002
    let i_com = Vec3::new(i_diag * 0.4, i_diag, i_diag)
    let q0 = match jt {
      PrismaticZ => 0.02 * @math.sin(i.to_double() * 0.3)
      _ => 0.04 * @math.sin(i.to_double() * 0.45)
    }
    let qt = match jt {
      PrismaticZ => 0.05 * @math.cos(i.to_double() * 0.2)
      _ => 0.12 * @math.cos(i.to_double() * 0.31)
    }
    let _ = tree.add_link(
      parent,
      jt,
      XTransform::new(rot, r),
      mass,
      seg_len,
      com,
      i_com,
      0.06,
      1.8,
      0.22,
      q0,
      qt,
    )
  }
  tree
}

pub fn build_branching_ragdoll() -> KinematicTree {
  let tree = KinematicTree::new(Vec3::new(0.0, -9.81, 0.0), -2.4)
  // Root pelvis chain (3 DOF via virtual revolute/prismatic)
  let root0 = tree.add_link(
    -1,
    PrismaticZ,
    XTransform::new(Mat3::identity(), Vec3::new(0.0, 0.6, 0.0)),
    4.2,
    0.25,
    Vec3::zero(),
    Vec3::new(0.18, 0.16, 0.20),
    0.15,
    8.0,
    1.2,
    0.05,
    0.0,
  )
  let pelvis = tree.add_link(
    root0,
    RevoluteX,
    XTransform::identity(),
    3.5,
    0.22,
    Vec3::new(0.0, 0.08, 0.0),
    Vec3::new(0.14, 0.12, 0.15),
    0.12,
    6.0,
    0.9,
    0.12,
    0.0,
  )

  // Spine -> Chest -> Neck -> Head -> Multi-link Hair/Cape Tendrils (total ~68 links)
  let mut cur_spine = pelvis
  for s = 0; s < 6; s = s + 1 {
    let jt = if s % 2 == 0 { RevoluteZ } else { RevoluteX }
    cur_spine = tree.add_link(
      cur_spine,
      jt,
      XTransform::new(Mat3::identity(), Vec3::new(0.0, 0.18, 0.0)),
      1.6 - s.to_double() * 0.12,
      0.18,
      Vec3::new(0.0, 0.09, 0.0),
      Vec3::new(0.04, 0.03, 0.04),
      0.08,
      3.5,
      0.45,
      0.08 * (s + 1).to_double() * 0.3,
      0.0,
    )
  }

  // Left & Right articulated arms with multi-link fingers
  for side = 0; side < 2; side = side + 1 {
    let sign = if side == 0 { -1.0 } else { 1.0 }
    let mut parent = cur_spine
    for k = 0; k < 14; k = k + 1 {
      let jt = match k % 3 {
        0 => RevoluteX
        1 => RevoluteY
        _ => RevoluteZ
      }
      let offset = if k == 0 {
        Vec3::new(sign * 0.24, 0.12, 0.0)
      } else {
        Vec3::new(sign * 0.16, 0.0, 0.0)
      }
      let m = 0.65 / (1.0 + k.to_double() * 0.15)
      parent = tree.add_link(
        parent,
        jt,
        XTransform::new(Mat3::identity(), offset),
        m,
        0.16,
        Vec3::new(sign * 0.08, 0.0, 0.0),
        Vec3::new(0.008, 0.008, 0.008),
        0.05,
        1.4,
        0.18,
        sign * 0.09 * @math.sin(k.to_double() * 0.5),
        sign * 0.2,
      )
    }
  }

  // Left & Right articulated legs + 16-link tail
  for leg = 0; leg < 2; leg = leg + 1 {
    let sign = if leg == 0 { -1.0 } else { 1.0 }
    let mut parent = pelvis
    for k = 0; k < 10; k = k + 1 {
      let jt = if k % 2 == 0 { RevoluteZ } else { RevoluteX }
      let offset = if k == 0 {
        Vec3::new(sign * 0.14, -0.14, 0.0)
      } else {
        Vec3::new(0.0, -0.19, 0.0)
      }
      let m = 1.4 / (1.0 + k.to_double() * 0.18)
      parent = tree.add_link(
        parent,
        jt,
        XTransform::new(Mat3::identity(), offset),
        m,
        0.19,
        Vec3::new(0.0, -0.09, 0.0),
        Vec3::new(0.015, 0.012, 0.015),
        0.07,
        2.6,
        0.35,
        0.07 * sign,
        0.0,
      )
    }
  }

  // 16-link dynamic tail attached to pelvis
  let mut tail = pelvis
  for t = 0; t < 16; t = t + 1 {
    let jt = if t % 2 == 0 { RevoluteY } else { RevoluteX }
    tail = tree.add_link(
      tail,
      jt,
      XTransform::new(Mat3::identity(), Vec3::new(0.0, 0.0, -0.15)),
      0.22,
      0.15,
      Vec3::new(0.0, 0.0, -0.075),
      Vec3::new(0.003, 0.003, 0.002),
      0.04,
      0.9,
      0.12,
      0.05 * @math.cos(t.to_double() * 0.4),
      0.0,
    )
  }

  tree
}
