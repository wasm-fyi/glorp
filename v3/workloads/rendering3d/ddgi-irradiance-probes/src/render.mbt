// Final Atrium Render Sampling Converged DDGI Octahedral Probes

struct RenderOutput {
  rgba : @buffer.Buffer
  grid : ProbeGrid
  indirect_pixels : Int
  mean_luma_x1000 : Int64
}

fn render_ddgi_scene(width : Int, height : Int) -> RenderOutput {
  let scene = build_atrium_scene()
  let grid = ProbeGrid::new(4, 3, 4, Vec3::new(-3.3, 0.55, -3.3), Vec3::new(2.2, 1.45, 2.2))
  let rng = Rng::new(0xDD61122A41A7C0DEUL)

  // Progressive 3-frame DDGI update so multi-bounce color bleeding converges
  for tick = 0; tick < 3; tick = tick + 1 {
    grid.update_pass(scene, tick, 0.85, rng)
  }

  let buf = @buffer.new(size_hint=width * height * 4)
  let cam_pos = Vec3::new(0.0, 2.05, 3.85)
  let cam_target = Vec3::new(0.0, 1.25, -0.8)
  let fwd = cam_target.sub(cam_pos).normalize()
  let right = fwd.cross(Vec3::new(0.0, 1.0, 0.0)).normalize()
  let up = right.cross(fwd).normalize()
  let aspect = width.to_double() / height.to_double()
  let fov_scale = 0.58

  let mut indirect_pixels = 0
  let mut luma_sum = 0.0

  for py = 0; py < height; py = py + 1 {
    let sy = 1.0 - ((py.to_double() + 0.5) / height.to_double()) * 2.0
    for px = 0; px < width; px = px + 1 {
      let sx = ((px.to_double() + 0.5) / width.to_double()) * 2.0 - 1.0
      let dir = fwd.add(right.scale(sx * aspect * fov_scale)).add(up.scale(sy * fov_scale)).normalize()

      let hit = intersect_scene(scene, cam_pos, dir, 30.0)
      let col = if !hit.hit {
        sample_sky(scene, dir)
      } else {
        let mut rad = hit.emission
        let ndl = max_d(0.0, hit.normal.dot(scene.sun_dir))
        if ndl > 0.0 && shadow_visible(scene, hit.pos, hit.normal, scene.sun_dir, 20.0) {
          rad = rad.add(hit.albedo.mul(scene.sun_radiance).scale(ndl * 0.318309886))
        }
        let indirect = grid.sample_irradiance(hit.pos, hit.normal, dir.neg())
        if indirect.luminance() > 1.0e-4 {
          indirect_pixels = indirect_pixels + 1
        }
        rad.add(hit.albedo.mul(indirect))
      }

      luma_sum = luma_sum + col.luminance()

      // ACES Filmic tone mapping + sRGB gamma
      let aces = fn(x : Double) -> Byte {
        let y = clamp_d((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0)
        let g = @math.pow(y, 1.0 / 2.2)
        (g * 255.0 + 0.5).to_int().to_byte()
      }
      buf.write_byte(aces(col.x))
      buf.write_byte(aces(col.y))
      buf.write_byte(aces(col.z))
      buf.write_byte(b'\xFF')
    }
  }

  let mean_luma_x1000 = (luma_sum / (width * height).to_double() * 1000.0).to_int64()
  { rgba: buf, grid, indirect_pixels, mean_luma_x1000 }
}
