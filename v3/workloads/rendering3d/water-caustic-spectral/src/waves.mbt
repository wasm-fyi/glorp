pub struct WaveComponent {
  kx : Double
  kz : Double
  amp : Double
  omega : Double
  steep : Double
}

fn build_wave_spectrum() -> Array[WaveComponent] {
  [
    { kx: 1.4, kz: 0.9, amp: 0.14, omega: 2.1, steep: 0.45 },
    { kx: -0.95, kz: 1.85, amp: 0.095, omega: 2.75, steep: 0.38 },
    { kx: 2.6, kz: -1.35, amp: 0.06, omega: 3.4, steep: 0.32 },
    { kx: 3.9, kz: 2.8, amp: 0.032, omega: 4.3, steep: 0.25 },
    { kx: -4.2, kz: -2.1, amp: 0.022, omega: 4.9, steep: 0.20 },
  ]
}

fn eval_wave_vertex(u : Double, v : Double, t : Double, waves : Array[WaveComponent]) -> (Vec3, Vec3) {
  // Domain spans [-4.0, 4.0] x [-4.0, 4.0], mean surface at y = 2.6
  let x0 = (u - 0.5) * 8.0
  let z0 = (v - 0.5) * 8.0
  let mut px = x0
  let mut py = 2.6
  let mut pz = z0

  let mut dpx_dx = 1.0
  let mut dpx_dz = 0.0
  let mut dpy_dx = 0.0
  let mut dpy_dz = 0.0
  let mut dpz_dx = 0.0
  let mut dpz_dz = 1.0

  for w in waves {
    let klen = (w.kx * w.kx + w.kz * w.kz).sqrt()
    let dx = w.kx / klen
    let dz = w.kz / klen
    let phase = w.kx * x0 + w.kz * z0 - w.omega * t
    let s = @math.sin(phase)
    let c = @math.cos(phase)
    let q = w.steep / (klen * w.amp * 5.0 + 1.0e-6)

    px = px + q * w.amp * dx * c
    pz = pz + q * w.amp * dz * c
    py = py + w.amp * s

    let wa = klen * w.amp
    dpx_dx = dpx_dx - q * wa * dx * dx * s
    dpx_dz = dpx_dz - q * wa * dx * dz * s
    dpz_dx = dpz_dx - q * wa * dx * dz * s
    dpz_dz = dpz_dz - q * wa * dz * dz * s
    dpy_dx = dpy_dx + dx * wa * c
    dpy_dz = dpy_dz + dz * wa * c
  }

  let tangent_x = Vec3::new(dpx_dx, dpy_dx, dpz_dx)
  let tangent_z = Vec3::new(dpx_dz, dpy_dz, dpz_dz)
  // Upward normal (+y)
  let normal = tangent_z.cross(tangent_x).norm()
  (Vec3::new(px, py, pz), normal)
}

pub fn generate_water_mesh(grid_n : Int, t : Double) -> Array[WaterTri] {
  let waves = build_wave_spectrum()
  let stride = grid_n + 1
  let pos : Array[Vec3] = Array::make(stride * stride, Vec3::new(0.0, 0.0, 0.0))
  let nrm : Array[Vec3] = Array::make(stride * stride, Vec3::new(0.0, 1.0, 0.0))

  for iz = 0; iz <= grid_n; iz = iz + 1 {
    let v = iz.to_double() / grid_n.to_double()
    for ix = 0; ix <= grid_n; ix = ix + 1 {
      let u = ix.to_double() / grid_n.to_double()
      let (p, n) = eval_wave_vertex(u, v, t, waves)
      let idx = iz * stride + ix
      pos[idx] = p
      nrm[idx] = n
    }
  }

  let tris : Array[WaterTri] = []
  for iz = 0; iz < grid_n; iz = iz + 1 {
    for ix = 0; ix < grid_n; ix = ix + 1 {
      let i00 = iz * stride + ix
      let i10 = i00 + 1
      let i01 = i00 + stride
      let i11 = i01 + 1

      let e1 = pos[i10].sub(pos[i00])
      let e2 = pos[i11].sub(pos[i00])
      let a1 = 0.5 * e1.cross(e2).dot(e1.cross(e2)).sqrt()
      tris.push({
        v0: pos[i00],
        v1: pos[i10],
        v2: pos[i11],
        n0: nrm[i00],
        n1: nrm[i10],
        n2: nrm[i11],
        area: a1,
      })

      let f1 = pos[i11].sub(pos[i00])
      let f2 = pos[i01].sub(pos[i00])
      let a2 = 0.5 * f1.cross(f2).dot(f1.cross(f2)).sqrt()
      tris.push({
        v0: pos[i00],
        v1: pos[i11],
        v2: pos[i01],
        n0: nrm[i00],
        n1: nrm[i11],
        n2: nrm[i01],
        area: a2,
      })
    }
  }
  tris
}

pub fn seabed_height(x : Double, z : Double) -> Double {
  // Gently sloped sandy seabed with ripple dunes around y = 0.0
  0.14 * @math.sin(x * 0.75 + z * 0.35) + 0.06 * @math.cos(x * 2.4 - z * 1.9) - 0.08 * z
}
