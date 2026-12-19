use crate::bvh::{Bvh, Ray};
use crate::scene::Scene;
use glam::{Mat4, Vec2, Vec3, Vec4};

#[derive(Clone, Copy, Debug)]
pub struct Camera {
    pub eye: Vec3,
    pub view_proj: Mat4,
    pub inv_view_proj: Mat4,
}

impl Camera {
    pub fn for_frame(frame: usize, width: usize, height: usize) -> Self {
        let t = frame as f32 * 0.14;
        let eye = Vec3::new(0.45 * libm::sinf(t), 2.15 + 0.08 * libm::cosf(t), 4.15 - 0.12 * t);
        let target = Vec3::new(0.0, 1.55, -1.5);
        let up = Vec3::Y;
        let fov_y = 54.0f32.to_radians();
        let aspect = (width as f32) / (height as f32);
        let view = Mat4::look_at_rh(eye, target, up);
        let proj = Mat4::perspective_rh(fov_y, aspect, 0.1, 50.0);
        let view_proj = proj * view;
        let inv_view_proj = view_proj.inverse();
        Self {
            eye,
            view_proj,
            inv_view_proj,
        }
    }

    #[inline]
    pub fn primary_ray(&self, px: f32, py: f32, width: usize, height: usize) -> Ray {
        let ndc_x = (2.0 * px / (width as f32)) - 1.0;
        let ndc_y = 1.0 - (2.0 * py / (height as f32));
        let clip_far = Vec4::new(ndc_x, ndc_y, 1.0, 1.0);
        let world_far = self.inv_view_proj * clip_far;
        let p_far = world_far.truncate() / world_far.w;
        let dir = (p_far - self.eye).normalize();
        Ray::new(self.eye, dir, 1e-3, 100.0)
    }

    #[inline]
    pub fn project_pixel(&self, world_pos: Vec3, width: usize, height: usize) -> Option<Vec2> {
        let clip = self.view_proj * Vec4::from((world_pos, 1.0));
        if clip.w <= 1e-4 {
            return None;
        }
        let ndc = clip.truncate() / clip.w;
        if ndc.x < -1.0 || ndc.x > 1.0 || ndc.y < -1.0 || ndc.y > 1.0 || ndc.z < 0.0 || ndc.z > 1.0 {
            return None;
        }
        let px = (ndc.x * 0.5 + 0.5) * (width as f32);
        let py = (0.5 - ndc.y * 0.5) * (height as f32);
        Some(Vec2::new(px, py))
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct GBufferPixel {
    pub pos: Vec3,
    pub normal: Vec3,
    pub geom_normal: Vec3,
    pub view_dir: Vec3,
    pub albedo: Vec3,
    pub metallic: f32,
    pub roughness: f32,
    pub depth: f32,
    pub motion: Vec2, // prev_pixel - curr_pixel
    pub mat_id: u32,
    pub valid: bool,
}

impl GBufferPixel {
    /// Bilateral geometric similarity test for spatiotemporal reservoir reuse.
    #[inline]
    pub fn is_similar(&self, other: &GBufferPixel) -> bool {
        if !self.valid || !other.valid {
            return false;
        }
        let cos_n = self.normal.dot(other.normal);
        if cos_n < 0.88 || self.mat_id != other.mat_id {
            return false;
        }
        let rel_depth = (self.depth - other.depth).abs() / self.depth.max(1e-3);
        rel_depth < 0.12
    }
}

pub fn render_gbuffer(
    scene: &Scene,
    bvh: &Bvh,
    cam: &Camera,
    prev_cam: Option<&Camera>,
    width: usize,
    height: usize,
) -> Vec<GBufferPixel> {
    let mut gbuf = vec![GBufferPixel::default(); width * height];
    for y in 0..height {
        for x in 0..width {
            let px = x as f32 + 0.5;
            let py = y as f32 + 0.5;
            let ray = cam.primary_ray(px, py, width, height);
            if let Some(hit) = bvh.trace_closest(&ray) {
                let tri = &scene.triangles[hit.tri_idx as usize];
                let mat = &scene.materials[tri.mat_id as usize];
                let w = 1.0 - hit.u - hit.v;
                let mut n = (tri.n0 * w + tri.n1 * hit.u + tri.n2 * hit.v).normalize_or_zero();
                let mut gn = tri.geom_normal;
                if gn.dot(ray.dir) > 0.0 {
                    gn = -gn;
                }
                if n.dot(gn) < 0.0 {
                    n = -n;
                }
                let pos = ray.origin + ray.dir * hit.t;
                let motion = if let Some(pcam) = prev_cam {
                    if let Some(prev_p) = pcam.project_pixel(pos, width, height) {
                        prev_p - Vec2::new(px, py)
                    } else {
                        Vec2::new(1e5, 1e5)
                    }
                } else {
                    Vec2::ZERO
                };
                gbuf[y * width + x] = GBufferPixel {
                    pos,
                    normal: n,
                    geom_normal: gn,
                    view_dir: -ray.dir,
                    albedo: mat.albedo,
                    metallic: mat.metallic,
                    roughness: mat.roughness,
                    depth: hit.t,
                    motion,
                    mat_id: tri.mat_id,
                    valid: true,
                };
            }
        }
    }
    gbuf
}
