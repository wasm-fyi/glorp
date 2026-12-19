use glam::{Affine2, Mat3, Vec2};
use rustc_hash::FxHashMap;
use smallvec::SmallVec;

use crate::lexer::NameBuf;

#[derive(Clone, Copy, Debug)]
pub struct Rgba {
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub a: u8,
}

impl Rgba {
    pub const BLACK: Self = Self { r: 0, g: 0, b: 0, a: 255 };

    #[inline]
    pub fn from_rgb_f32(r: f32, g: f32, b: f32, alpha: f32) -> Self {
        Self {
            r: (r.clamp(0.0, 1.0) * 255.0 + 0.5) as u8,
            g: (g.clamp(0.0, 1.0) * 255.0 + 0.5) as u8,
            b: (b.clamp(0.0, 1.0) * 255.0 + 0.5) as u8,
            a: (alpha.clamp(0.0, 1.0) * 255.0 + 0.5) as u8,
        }
    }

    #[inline]
    pub fn from_cmyk_f32(c: f32, m: f32, y: f32, k: f32, alpha: f32) -> Self {
        let r = (1.0 - c.clamp(0.0, 1.0)) * (1.0 - k.clamp(0.0, 1.0));
        let g = (1.0 - m.clamp(0.0, 1.0)) * (1.0 - k.clamp(0.0, 1.0));
        let b = (1.0 - y.clamp(0.0, 1.0)) * (1.0 - k.clamp(0.0, 1.0));
        Self::from_rgb_f32(r, g, b, alpha)
    }

    #[inline]
    pub fn from_gray_f32(gray: f32, alpha: f32) -> Self {
        Self::from_rgb_f32(gray, gray, gray, alpha)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LineCap {
    Butt = 0,
    Round = 1,
    Square = 2,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LineJoin {
    Miter = 0,
    Round = 1,
    Bevel = 2,
}

#[derive(Clone, Debug)]
pub struct TextState {
    pub font_name: NameBuf,
    pub font_size: f32,
    pub char_space: f32,
    pub word_space: f32,
    pub horiz_scale: f32, // percentage (default 100.0)
    pub leading: f32,
    pub rise: f32,
    pub render_mode: u8,
    pub tm: Affine2,
    pub tlm: Affine2,
}

impl Default for TextState {
    fn default() -> Self {
        Self {
            font_name: NameBuf::from_slice(b"F1"),
            font_size: 12.0,
            char_space: 0.0,
            word_space: 0.0,
            horiz_scale: 100.0,
            leading: 0.0,
            rise: 0.0,
            render_mode: 0,
            tm: Affine2::IDENTITY,
            tlm: Affine2::IDENTITY,
        }
    }
}

#[derive(Clone, Debug)]
pub struct ExtGState {
    pub fill_alpha: Option<f32>,
    pub stroke_alpha: Option<f32>,
    pub line_width: Option<f32>,
    pub line_cap: Option<LineCap>,
    pub line_join: Option<LineJoin>,
    pub miter_limit: Option<f32>,
}

#[derive(Clone, Debug)]
pub struct GraphicsState {
    pub ctm: Affine2,
    pub fill_rgb: [f32; 3],
    pub stroke_rgb: [f32; 3],
    pub fill_alpha: f32,
    pub stroke_alpha: f32,
    pub line_width: f32,
    pub line_cap: LineCap,
    pub line_join: LineJoin,
    pub miter_limit: f32,
    pub dash_array: SmallVec<[f32; 8]>,
    pub dash_phase: f32,
    pub text: TextState,
    pub clip_mask: Vec<u8>,
}

impl GraphicsState {
    pub fn new(pixel_count: usize) -> Self {
        Self {
            ctm: Affine2::IDENTITY,
            fill_rgb: [0.0, 0.0, 0.0],
            stroke_rgb: [0.0, 0.0, 0.0],
            fill_alpha: 1.0,
            stroke_alpha: 1.0,
            line_width: 1.0,
            line_cap: LineCap::Butt,
            line_join: LineJoin::Miter,
            miter_limit: 10.0,
            dash_array: SmallVec::new(),
            dash_phase: 0.0,
            text: TextState::default(),
            clip_mask: vec![255u8; pixel_count],
        }
    }

    #[inline]
    pub fn fill_color(&self) -> Rgba {
        Rgba::from_rgb_f32(
            self.fill_rgb[0],
            self.fill_rgb[1],
            self.fill_rgb[2],
            self.fill_alpha,
        )
    }

    #[inline]
    pub fn stroke_color(&self) -> Rgba {
        Rgba::from_rgb_f32(
            self.stroke_rgb[0],
            self.stroke_rgb[1],
            self.stroke_rgb[2],
            self.stroke_alpha,
        )
    }

    #[inline]
    pub fn concat_matrix(&mut self, a: f32, b: f32, c: f32, d: f32, e: f32, f: f32) {
        // PDF row-vector matrix [a b 0; c d 0; e f 1] -> column-vector Affine2:
        // x' = a*x + c*y + e, y' = b*x + d*y + f
        let m = Affine2::from_cols(
            Vec2::new(a, b),
            Vec2::new(c, d),
            Vec2::new(e, f),
        );
        self.ctm = self.ctm * m;
    }

    #[inline]
    pub fn device_stroke_width(&self) -> f32 {
        let sx = self.ctm.matrix2.x_axis.length();
        let sy = self.ctm.matrix2.y_axis.length();
        let avg = 0.5 * (sx + sy);
        (self.line_width * avg).max(0.5)
    }

    pub fn text_rendering_matrix(&self) -> Mat3 {
        let t = &self.text;
        let tfs = t.font_size;
        let th = t.horiz_scale * 0.01;
        let t_scale = Affine2::from_cols(
            Vec2::new(tfs * th, 0.0),
            Vec2::new(0.0, tfs),
            Vec2::new(0.0, t.rise),
        );
        let combined = self.ctm * t.tm * t_scale;
        Mat3::from(combined)
    }
}

pub struct GStateStack {
    pub stack: Vec<GraphicsState>,
    pub current: GraphicsState,
    pub ext_gstates: FxHashMap<NameBuf, ExtGState>,
}

impl GStateStack {
    pub fn new(pixel_count: usize) -> Self {
        Self {
            stack: Vec::with_capacity(16),
            current: GraphicsState::new(pixel_count),
            ext_gstates: FxHashMap::default(),
        }
    }

    pub fn save(&mut self) {
        if self.stack.len() < 64 {
            self.stack.push(self.current.clone());
        }
    }

    pub fn restore(&mut self) {
        if let Some(prev) = self.stack.pop() {
            self.current = prev;
        }
    }

    pub fn apply_ext_gstate(&mut self, name: &[u8]) {
        if let Some(gs) = self.ext_gstates.get(name) {
            if let Some(a) = gs.fill_alpha {
                self.current.fill_alpha = a;
            }
            if let Some(a) = gs.stroke_alpha {
                self.current.stroke_alpha = a;
            }
            if let Some(lw) = gs.line_width {
                self.current.line_width = lw;
            }
            if let Some(lc) = gs.line_cap {
                self.current.line_cap = lc;
            }
            if let Some(lj) = gs.line_join {
                self.current.line_join = lj;
            }
            if let Some(ml) = gs.miter_limit {
                self.current.miter_limit = ml;
            }
        }
    }
}
