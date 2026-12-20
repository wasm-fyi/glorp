use alloc::vec::Vec;
use core::f64::consts::PI;
use libm::{atan, cos, sin, sqrt};

#[derive(Clone, Copy)]
pub struct Panel {
    pub x1: f64,
    pub y1: f64,
    pub xc: f64,
    pub yc: f64,
    pub length: f64,
    pub cos_th: f64,
    pub sin_th: f64,
    pub nx: f64,
    pub ny: f64,
    pub tx: f64,
    pub ty: f64,
    pub element_id: usize,
}

pub struct AirfoilElement {
    pub start_panel: usize,
    pub end_panel: usize,
}

pub struct MultiElementAirfoil {
    pub panels: Vec<Panel>,
    pub elements: Vec<AirfoilElement>,
    pub ref_chord: f64,
}

impl MultiElementAirfoil {
    pub fn new(ref_chord: f64) -> Self {
        Self {
            panels: Vec::new(),
            elements: Vec::new(),
            ref_chord,
        }
    }

    /// Appends a NACA 4-digit airfoil element discretized clockwise from TE -> lower -> LE -> upper -> TE.
    pub fn add_naca4(
        &mut self,
        max_camber: f64,
        camber_pos: f64,
        thickness: f64,
        chord: f64,
        x_offset: f64,
        y_offset: f64,
        pitch_deg: f64,
        half_panels: usize,
    ) {
        let n_pts = 2 * half_panels + 1;
        let mut vx = Vec::with_capacity(n_pts);
        let mut vy = Vec::with_capacity(n_pts);

        let pitch_rad = pitch_deg * PI / 180.0;
        let cp = cos(pitch_rad);
        let sp = sin(pitch_rad);

        for k in 0..n_pts {
            // beta goes 0 -> pi (lower TE -> LE) -> 2*pi (LE -> upper TE)
            let beta = (k as f64) * PI / (half_panels as f64);
            let xc = 0.5 * (1.0 + cos(beta)); // 1 -> 0 -> 1

            // Standard closed-TE NACA 4-digit thickness distribution
            let yt = 5.0
                * thickness
                * (0.2969 * sqrt(xc)
                    - 0.1260 * xc
                    - 0.3516 * xc * xc
                    + 0.2843 * xc * xc * xc
                    - 0.1036 * xc * xc * xc * xc);

            let (yc, dyc_dx) = if max_camber > 0.0 && camber_pos > 0.0 && camber_pos < 1.0 {
                if xc < camber_pos {
                    let y = (max_camber / (camber_pos * camber_pos))
                        * (2.0 * camber_pos * xc - xc * xc);
                    let dy = (2.0 * max_camber / (camber_pos * camber_pos)) * (camber_pos - xc);
                    (y, dy)
                } else {
                    let denom = (1.0 - camber_pos) * (1.0 - camber_pos);
                    let y = (max_camber / denom) * ((1.0 - 2.0 * camber_pos) + 2.0 * camber_pos * xc - xc * xc);
                    let dy = (2.0 * max_camber / denom) * (camber_pos - xc);
                    (y, dy)
                }
            } else {
                (0.0, 0.0)
            };

            let theta_c = atan(dyc_dx);
            let is_lower = k <= half_panels;
            let (xl, yl) = if is_lower {
                (xc + yt * sin(theta_c), yc - yt * cos(theta_c))
            } else {
                (xc - yt * sin(theta_c), yc + yt * cos(theta_c))
            };

            // Scale by chord, rotate by pitch_deg (nose-up positive = clockwise in x,y -> -pitch)
            let sx = xl * chord;
            let sy = yl * chord;
            let gx = x_offset + sx * cp + sy * sp;
            let gy = y_offset - sx * sp + sy * cp;
            vx.push(gx);
            vy.push(gy);
        }

        // Ensure exact TE closure
        vx[n_pts - 1] = vx[0];
        vy[n_pts - 1] = vy[0];

        let elem_id = self.elements.len();
        let start_panel = self.panels.len();

        for i in 0..(n_pts - 1) {
            let x1 = vx[i];
            let y1 = vy[i];
            let x2 = vx[i + 1];
            let y2 = vy[i + 1];
            let dx = x2 - x1;
            let dy = y2 - y1;
            let length = sqrt(dx * dx + dy * dy);
            let cos_th = dx / length;
            let sin_th = dy / length;
            let tx = cos_th;
            let ty = sin_th;
            let nx = -sin_th;
            let ny = cos_th;
            self.panels.push(Panel {
                x1,
                y1,
                xc: 0.5 * (x1 + x2),
                yc: 0.5 * (y1 + y2),
                length,
                cos_th,
                sin_th,
                nx,
                ny,
                tx,
                ty,
                element_id: elem_id,
            });
        }

        let end_panel = self.panels.len();
        self.elements.push(AirfoilElement {
            start_panel,
            end_panel,
        });
    }
}
