use crate::scene::RgbImage;
use crate::simd_ops::patch_ssd_5x5_relaxed;
use rand_chacha::ChaCha8Rng;
use rand_core::RngCore;

pub const PATCH_R: usize = 2; // 5x5 patches

#[derive(Clone, Copy, Default)]
pub struct NnfEntry {
    pub sx: i16,
    pub sy: i16,
    pub dist: f32,
}

pub struct NearestNeighborField {
    pub w: usize,
    pub h: usize,
    pub entries: Vec<NnfEntry>,
    pub valid_src: Vec<bool>,
    pub src_coords: Vec<(usize, usize)>,
}

impl NearestNeighborField {
    pub fn new(w: usize, h: usize, mask: &[bool]) -> Self {
        let mut valid_src = vec![false; w * h];
        let mut src_coords = Vec::with_capacity(w * h);

        for y in PATCH_R..(h - PATCH_R) {
            for x in PATCH_R..(w - PATCH_R) {
                let mut ok = true;
                'patch_chk: for dy in 0..=2 * PATCH_R {
                    for dx in 0..=2 * PATCH_R {
                        if mask[(y + dy - PATCH_R) * w + (x + dx - PATCH_R)] {
                            ok = false;
                            break 'patch_chk;
                        }
                    }
                }
                if ok {
                    valid_src[y * w + x] = true;
                    src_coords.push((x, y));
                }
            }
        }

        Self {
            w,
            h,
            entries: vec![NnfEntry::default(); w * h],
            valid_src,
            src_coords,
        }
    }

    pub fn init_random(&mut self, img: &RgbImage, rng: &mut ChaCha8Rng) {
        let n_src = self.src_coords.len();
        if n_src == 0 {
            return;
        }
        for y in PATCH_R..(self.h - PATCH_R) {
            for x in PATCH_R..(self.w - PATCH_R) {
                let (sx, sy) = if self.valid_src[y * self.w + x] {
                    (x, y)
                } else {
                    let pick = (rng.next_u32() as usize) % n_src;
                    self.src_coords[pick]
                };
                let d = if sx == x && sy == y {
                    0.0
                } else {
                    unsafe { patch_ssd_5x5_relaxed(&img.data, self.w, x, y, sx, sy, f32::MAX) }
                };
                self.entries[y * self.w + x] = NnfEntry {
                    sx: sx as i16,
                    sy: sy as i16,
                    dist: d,
                };
            }
        }
    }

    pub fn run_patchmatch(&mut self, img: &RgbImage, mask_dilated: &[bool], iters: usize, rng: &mut ChaCha8Rng) {
        let w = self.w;
        let h = self.h;
        if self.src_coords.is_empty() {
            return;
        }

        for iter in 0..iters {
            let reverse = (iter & 1) == 1;
            let y_range: Box<dyn Iterator<Item = usize>> = if reverse {
                Box::new((PATCH_R..(h - PATCH_R)).rev())
            } else {
                Box::new(PATCH_R..(h - PATCH_R))
            };

            for y in y_range {
                let x_range: Box<dyn Iterator<Item = usize>> = if reverse {
                    Box::new((PATCH_R..(w - PATCH_R)).rev())
                } else {
                    Box::new(PATCH_R..(w - PATCH_R))
                };

                for x in x_range {
                    let idx = y * w + x;
                    if !mask_dilated[idx] {
                        continue;
                    }

                    let mut best = self.entries[idx];
                    // Re-evaluate current match on updated EM image
                    best.dist = unsafe {
                        patch_ssd_5x5_relaxed(
                            &img.data,
                            w,
                            x,
                            y,
                            best.sx as usize,
                            best.sy as usize,
                            f32::MAX,
                        )
                    };

                    // Propagation step along scan order
                    let nx = if reverse { x + 1 } else { x - 1 };
                    let ny = if reverse { y + 1 } else { y - 1 };

                    if nx >= PATCH_R && nx < w - PATCH_R {
                        let nb = self.entries[y * w + nx];
                        let cand_x = nb.sx as isize + if reverse { -1 } else { 1 };
                        let cand_y = nb.sy as isize;
                        self.try_candidate(img, x, y, cand_x, cand_y, &mut best);
                    }
                    if ny >= PATCH_R && ny < h - PATCH_R {
                        let nb = self.entries[ny * w + x];
                        let cand_x = nb.sx as isize;
                        let cand_y = nb.sy as isize + if reverse { -1 } else { 1 };
                        self.try_candidate(img, x, y, cand_x, cand_y, &mut best);
                    }

                    // Random search with exponentially decaying radius
                    let mut radius = w.max(h) as isize / 2;
                    while radius >= 1 {
                        let rx = best.sx as isize + ((rng.next_u32() as isize) % (2 * radius + 1)) - radius;
                        let ry = best.sy as isize + ((rng.next_u32() as isize) % (2 * radius + 1)) - radius;
                        self.try_candidate(img, x, y, rx, ry, &mut best);
                        radius >>= 1;
                    }

                    self.entries[idx] = best;
                }
            }
        }
    }

    #[inline]
    fn try_candidate(
        &self,
        img: &RgbImage,
        x: usize,
        y: usize,
        cand_x: isize,
        cand_y: isize,
        best: &mut NnfEntry,
    ) {
        if cand_x < PATCH_R as isize
            || cand_y < PATCH_R as isize
            || cand_x >= (self.w - PATCH_R) as isize
            || cand_y >= (self.h - PATCH_R) as isize
        {
            return;
        }
        let cx = cand_x as usize;
        let cy = cand_y as usize;
        if !self.valid_src[cy * self.w + cx] {
            return;
        }
        let d = unsafe { patch_ssd_5x5_relaxed(&img.data, self.w, x, y, cx, cy, best.dist) };
        if d < best.dist {
            best.sx = cx as i16;
            best.sy = cy as i16;
            best.dist = d;
        }
    }
}
