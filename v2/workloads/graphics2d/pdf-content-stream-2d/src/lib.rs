mod corpus;
mod font;
mod gstate;
mod lexer;
mod path;
mod raster;

use glam::{Affine2, Vec2};
use miniz_oxide::inflate::decompress_to_vec_zlib;
use rustc_hash::FxHashMap;
use smallvec::SmallVec;
use xxhash_rust::xxh3::xxh3_64;

use crate::corpus::build_corpus;
use crate::font::FontFace;
use crate::gstate::{ExtGState, GStateStack, LineCap, LineJoin, Rgba};
use crate::lexer::{Lexer, NameBuf, Op, PdfVal, Token};
use crate::path::{flatten_path, stroke_to_fill_subpaths, PdfPath};
use crate::raster::{Canvas, FillRule, CANVAS_H, CANVAS_W};

struct PdfVm {
    canvas: Canvas,
    gstate: GStateStack,
    path: PdfPath,
    font: FontFace,
    forms: FxHashMap<NameBuf, Vec<u8>>,
    in_text: bool,
    ops_executed: u64,
    glyphs_drawn: u64,
    paths_painted: u64,
}

impl PdfVm {
    fn new() -> Self {
        let mut gstate = GStateStack::new(CANVAS_W * CANVAS_H);
        gstate.ext_gstates.insert(
            NameBuf::from_slice(b"GSAlpha"),
            ExtGState {
                fill_alpha: Some(0.72),
                stroke_alpha: Some(0.85),
                line_width: None,
                line_cap: None,
                line_join: None,
                miter_limit: None,
            },
        );
        Self {
            canvas: Canvas::new(CANVAS_W, CANVAS_H),
            gstate,
            path: PdfPath::default(),
            font: FontFace::build_default(),
            forms: FxHashMap::default(),
            in_text: false,
            ops_executed: 0,
            glyphs_drawn: 0,
            paths_painted: 0,
        }
    }

    fn pop_f32(stack: &mut SmallVec<[PdfVal; 16]>) -> f32 {
        stack.pop().and_then(|v| v.as_f32()).unwrap_or(0.0)
    }

    fn paint_path(&mut self, close: bool, fill: Option<FillRule>, stroke: bool) {
        if close {
            self.path.close();
        }
        if !self.path.is_empty() {
            let subs = flatten_path(&self.path, self.gstate.current.ctm);
            if let Some(rule) = fill {
                let col = self.gstate.current.fill_color();
                self.canvas
                    .fill_subpaths(&subs, col, rule, &self.gstate.current.clip_mask);
                self.paths_painted += 1;
            }
            if stroke {
                let half_w = self.gstate.current.device_stroke_width() * 0.5;
                let stroke_subs = stroke_to_fill_subpaths(
                    &subs,
                    half_w,
                    self.gstate.current.line_cap,
                    self.gstate.current.line_join,
                    self.gstate.current.miter_limit,
                    &self.gstate.current.dash_array,
                    self.gstate.current.dash_phase,
                );
                let col = self.gstate.current.stroke_color();
                self.canvas.fill_subpaths(
                    &stroke_subs,
                    col,
                    FillRule::NonZero,
                    &self.gstate.current.clip_mask,
                );
                self.paths_painted += 1;
            }
        }
        self.path.clear();
    }

    fn show_bytes(&mut self, bytes: &[u8]) {
        if !self.in_text {
            return;
        }
        let mut prev_ch: Option<u8> = None;
        for &ch in bytes {
            if let Some(p) = prev_ch {
                if let Some(&kern) = self.font.kerning.get(&(p, ch)) {
                    let tx = -(kern * 0.001) * self.gstate.current.text.font_size
                        * (self.gstate.current.text.horiz_scale * 0.01);
                    self.gstate.current.text.tm =
                        self.gstate.current.text.tm * Affine2::from_translation(Vec2::new(tx, 0.0));
                }
            }

            let trm = self.gstate.current.text_rendering_matrix();
            let scale_1000 = Affine2::from_scale(Vec2::splat(0.001));
            let trm_aff = Affine2::from_mat2_translation(
                glam::Mat2::from_cols(trm.x_axis.truncate(), trm.y_axis.truncate()),
                trm.z_axis.truncate(),
            ) * scale_1000;

            let mut gpath = PdfPath::default();
            let adv = self.font.emit_glyph_path(ch, trm_aff, &mut gpath);
            if !gpath.is_empty() {
                let subs = flatten_path(&gpath, Affine2::IDENTITY);
                let mode = self.gstate.current.text.render_mode;
                if mode == 0 || mode == 2 || mode == 4 || mode == 6 {
                    let col = self.gstate.current.fill_color();
                    self.canvas.fill_subpaths(
                        &subs,
                        col,
                        FillRule::NonZero,
                        &self.gstate.current.clip_mask,
                    );
                }
                if mode == 1 || mode == 2 || mode == 5 || mode == 6 {
                    let half_w = self.gstate.current.device_stroke_width() * 0.5;
                    let stroke_subs = stroke_to_fill_subpaths(
                        &subs,
                        half_w,
                        self.gstate.current.line_cap,
                        self.gstate.current.line_join,
                        self.gstate.current.miter_limit,
                        &self.gstate.current.dash_array,
                        self.gstate.current.dash_phase,
                    );
                    let col = self.gstate.current.stroke_color();
                    self.canvas.fill_subpaths(
                        &stroke_subs,
                        col,
                        FillRule::NonZero,
                        &self.gstate.current.clip_mask,
                    );
                }
            }

            let t = &self.gstate.current.text;
            let extra_w = if ch == b' ' { t.word_space } else { 0.0 };
            let dx = ((adv * 0.001) * t.font_size + t.char_space + extra_w) * (t.horiz_scale * 0.01);
            self.gstate.current.text.tm =
                self.gstate.current.text.tm * Affine2::from_translation(Vec2::new(dx, 0.0));
            self.glyphs_drawn += 1;
            prev_ch = Some(ch);
        }
    }

    fn execute_stream(&mut self, stream: &[u8], depth: u8) {
        if depth > 8 {
            return;
        }
        let mut lexer = Lexer::new(stream);
        let mut ops: SmallVec<[PdfVal; 16]> = SmallVec::new();

        while let Some(tok) = lexer.next_token() {
            match tok {
                Token::Val(v) => {
                    if ops.len() < 32 {
                        ops.push(v);
                    }
                }
                Token::Op(op) => {
                    self.ops_executed += 1;
                    match op {
                        Op::Save => self.gstate.save(),
                        Op::Restore => self.gstate.restore(),
                        Op::Concat => {
                            let f = Self::pop_f32(&mut ops);
                            let e = Self::pop_f32(&mut ops);
                            let d = Self::pop_f32(&mut ops);
                            let c = Self::pop_f32(&mut ops);
                            let b = Self::pop_f32(&mut ops);
                            let a = Self::pop_f32(&mut ops);
                            self.gstate.current.concat_matrix(a, b, c, d, e, f);
                        }
                        Op::LineWidth => {
                            self.gstate.current.line_width = Self::pop_f32(&mut ops).max(0.1);
                        }
                        Op::LineCap => {
                            let v = Self::pop_f32(&mut ops) as i32;
                            self.gstate.current.line_cap = match v {
                                1 => LineCap::Round,
                                2 => LineCap::Square,
                                _ => LineCap::Butt,
                            };
                        }
                        Op::LineJoin => {
                            let v = Self::pop_f32(&mut ops) as i32;
                            self.gstate.current.line_join = match v {
                                1 => LineJoin::Round,
                                2 => LineJoin::Bevel,
                                _ => LineJoin::Miter,
                            };
                        }
                        Op::MiterLimit => {
                            self.gstate.current.miter_limit = Self::pop_f32(&mut ops).max(1.0);
                        }
                        Op::Dash => {
                            let phase = Self::pop_f32(&mut ops);
                            let arr = ops.pop();
                            self.gstate.current.dash_array.clear();
                            if let Some(PdfVal::Array(items)) = arr {
                                for it in items {
                                    if let Some(v) = it.as_f32() {
                                        self.gstate.current.dash_array.push(v.max(0.0));
                                    }
                                }
                            }
                            self.gstate.current.dash_phase = phase;
                        }
                        Op::ExtGState => {
                            if let Some(PdfVal::Name(n)) = ops.pop() {
                                self.gstate.apply_ext_gstate(&n);
                            }
                        }
                        Op::FillRgb => {
                            let b = Self::pop_f32(&mut ops);
                            let g = Self::pop_f32(&mut ops);
                            let r = Self::pop_f32(&mut ops);
                            self.gstate.current.fill_rgb = [r, g, b];
                        }
                        Op::StrokeRgb => {
                            let b = Self::pop_f32(&mut ops);
                            let g = Self::pop_f32(&mut ops);
                            let r = Self::pop_f32(&mut ops);
                            self.gstate.current.stroke_rgb = [r, g, b];
                        }
                        Op::FillCmyk => {
                            let k = Self::pop_f32(&mut ops);
                            let y = Self::pop_f32(&mut ops);
                            let m = Self::pop_f32(&mut ops);
                            let c = Self::pop_f32(&mut ops);
                            let rgba = Rgba::from_cmyk_f32(c, m, y, k, 1.0);
                            self.gstate.current.fill_rgb =
                                [rgba.r as f32 / 255.0, rgba.g as f32 / 255.0, rgba.b as f32 / 255.0];
                        }
                        Op::StrokeCmyk => {
                            let k = Self::pop_f32(&mut ops);
                            let y = Self::pop_f32(&mut ops);
                            let m = Self::pop_f32(&mut ops);
                            let c = Self::pop_f32(&mut ops);
                            let rgba = Rgba::from_cmyk_f32(c, m, y, k, 1.0);
                            self.gstate.current.stroke_rgb =
                                [rgba.r as f32 / 255.0, rgba.g as f32 / 255.0, rgba.b as f32 / 255.0];
                        }
                        Op::FillGray => {
                            let g = Self::pop_f32(&mut ops);
                            self.gstate.current.fill_rgb = [g, g, g];
                        }
                        Op::StrokeGray => {
                            let g = Self::pop_f32(&mut ops);
                            self.gstate.current.stroke_rgb = [g, g, g];
                        }
                        Op::MoveTo => {
                            let y = Self::pop_f32(&mut ops);
                            let x = Self::pop_f32(&mut ops);
                            self.path.move_to(Vec2::new(x, y));
                        }
                        Op::LineTo => {
                            let y = Self::pop_f32(&mut ops);
                            let x = Self::pop_f32(&mut ops);
                            self.path.line_to(Vec2::new(x, y));
                        }
                        Op::CurveTo => {
                            let y3 = Self::pop_f32(&mut ops);
                            let x3 = Self::pop_f32(&mut ops);
                            let y2 = Self::pop_f32(&mut ops);
                            let x2 = Self::pop_f32(&mut ops);
                            let y1 = Self::pop_f32(&mut ops);
                            let x1 = Self::pop_f32(&mut ops);
                            self.path
                                .curve_to(Vec2::new(x1, y1), Vec2::new(x2, y2), Vec2::new(x3, y3));
                        }
                        Op::CurveV => {
                            let y3 = Self::pop_f32(&mut ops);
                            let x3 = Self::pop_f32(&mut ops);
                            let y2 = Self::pop_f32(&mut ops);
                            let x2 = Self::pop_f32(&mut ops);
                            self.path.curve_v(Vec2::new(x2, y2), Vec2::new(x3, y3));
                        }
                        Op::CurveY => {
                            let y3 = Self::pop_f32(&mut ops);
                            let x3 = Self::pop_f32(&mut ops);
                            let y1 = Self::pop_f32(&mut ops);
                            let x1 = Self::pop_f32(&mut ops);
                            self.path.curve_y(Vec2::new(x1, y1), Vec2::new(x3, y3));
                        }
                        Op::ClosePath => self.path.close(),
                        Op::Rect => {
                            let h = Self::pop_f32(&mut ops);
                            let w = Self::pop_f32(&mut ops);
                            let y = Self::pop_f32(&mut ops);
                            let x = Self::pop_f32(&mut ops);
                            self.path.rect(x, y, w, h);
                        }
                        Op::Stroke => self.paint_path(false, None, true),
                        Op::CloseStroke => self.paint_path(true, None, true),
                        Op::FillNonZero => self.paint_path(false, Some(FillRule::NonZero), false),
                        Op::FillEvenOdd => self.paint_path(false, Some(FillRule::EvenOdd), false),
                        Op::FillStrokeNZ => self.paint_path(false, Some(FillRule::NonZero), true),
                        Op::FillStrokeEO => self.paint_path(false, Some(FillRule::EvenOdd), true),
                        Op::CloseFillStrokeNZ => self.paint_path(true, Some(FillRule::NonZero), true),
                        Op::CloseFillStrokeEO => self.paint_path(true, Some(FillRule::EvenOdd), true),
                        Op::EndPath => self.path.clear(),
                        Op::ClipNZ => {
                            if !self.path.is_empty() {
                                let subs = flatten_path(&self.path, self.gstate.current.ctm);
                                self.canvas.intersect_clip(
                                    &subs,
                                    FillRule::NonZero,
                                    &mut self.gstate.current.clip_mask,
                                );
                            }
                        }
                        Op::ClipEO => {
                            if !self.path.is_empty() {
                                let subs = flatten_path(&self.path, self.gstate.current.ctm);
                                self.canvas.intersect_clip(
                                    &subs,
                                    FillRule::EvenOdd,
                                    &mut self.gstate.current.clip_mask,
                                );
                            }
                        }
                        Op::BeginText => {
                            self.in_text = true;
                            self.gstate.current.text.tm = Affine2::IDENTITY;
                            self.gstate.current.text.tlm = Affine2::IDENTITY;
                        }
                        Op::EndText => {
                            self.in_text = false;
                        }
                        Op::TextFont => {
                            let size = Self::pop_f32(&mut ops);
                            if let Some(PdfVal::Name(n)) = ops.pop() {
                                self.gstate.current.text.font_name = n;
                            }
                            self.gstate.current.text.font_size = size;
                        }
                        Op::TextMatrix => {
                            let f = Self::pop_f32(&mut ops);
                            let e = Self::pop_f32(&mut ops);
                            let d = Self::pop_f32(&mut ops);
                            let c = Self::pop_f32(&mut ops);
                            let b = Self::pop_f32(&mut ops);
                            let a = Self::pop_f32(&mut ops);
                            let m = Affine2::from_cols(
                                Vec2::new(a, b),
                                Vec2::new(c, d),
                                Vec2::new(e, f),
                            );
                            self.gstate.current.text.tm = m;
                            self.gstate.current.text.tlm = m;
                        }
                        Op::TextMove => {
                            let ty = Self::pop_f32(&mut ops);
                            let tx = Self::pop_f32(&mut ops);
                            let m = self.gstate.current.text.tlm
                                * Affine2::from_translation(Vec2::new(tx, ty));
                            self.gstate.current.text.tlm = m;
                            self.gstate.current.text.tm = m;
                        }
                        Op::TextMoveSet => {
                            let ty = Self::pop_f32(&mut ops);
                            let tx = Self::pop_f32(&mut ops);
                            self.gstate.current.text.leading = -ty;
                            let m = self.gstate.current.text.tlm
                                * Affine2::from_translation(Vec2::new(tx, ty));
                            self.gstate.current.text.tlm = m;
                            self.gstate.current.text.tm = m;
                        }
                        Op::TextLeading => {
                            self.gstate.current.text.leading = Self::pop_f32(&mut ops);
                        }
                        Op::TextNextLn => {
                            let tl = self.gstate.current.text.leading;
                            let m = self.gstate.current.text.tlm
                                * Affine2::from_translation(Vec2::new(0.0, -tl));
                            self.gstate.current.text.tlm = m;
                            self.gstate.current.text.tm = m;
                        }
                        Op::CharSpace => {
                            self.gstate.current.text.char_space = Self::pop_f32(&mut ops);
                        }
                        Op::WordSpace => {
                            self.gstate.current.text.word_space = Self::pop_f32(&mut ops);
                        }
                        Op::HorizScale => {
                            self.gstate.current.text.horiz_scale = Self::pop_f32(&mut ops);
                        }
                        Op::TextRise => {
                            self.gstate.current.text.rise = Self::pop_f32(&mut ops);
                        }
                        Op::TextRender => {
                            self.gstate.current.text.render_mode = Self::pop_f32(&mut ops) as u8;
                        }
                        Op::ShowText => {
                            if let Some(PdfVal::Str(s)) = ops.pop() {
                                self.show_bytes(&s);
                            }
                        }
                        Op::ShowArray => {
                            if let Some(PdfVal::Array(arr)) = ops.pop() {
                                for item in arr {
                                    match item {
                                        PdfVal::Str(s) => self.show_bytes(&s),
                                        PdfVal::Number(adj) => {
                                            let t = &self.gstate.current.text;
                                            let dx = -(adj * 0.001)
                                                * t.font_size
                                                * (t.horiz_scale * 0.01);
                                            self.gstate.current.text.tm = self.gstate.current.text.tm
                                                * Affine2::from_translation(Vec2::new(dx, 0.0));
                                        }
                                        _ => {}
                                    }
                                }
                            }
                        }
                        Op::NextShow => {
                            let tl = self.gstate.current.text.leading;
                            let m = self.gstate.current.text.tlm
                                * Affine2::from_translation(Vec2::new(0.0, -tl));
                            self.gstate.current.text.tlm = m;
                            self.gstate.current.text.tm = m;
                            if let Some(PdfVal::Str(s)) = ops.pop() {
                                self.show_bytes(&s);
                            }
                        }
                        Op::NextShowSp => {
                            let s = ops.pop();
                            let ac = Self::pop_f32(&mut ops);
                            let aw = Self::pop_f32(&mut ops);
                            self.gstate.current.text.word_space = aw;
                            self.gstate.current.text.char_space = ac;
                            let tl = self.gstate.current.text.leading;
                            let m = self.gstate.current.text.tlm
                                * Affine2::from_translation(Vec2::new(0.0, -tl));
                            self.gstate.current.text.tlm = m;
                            self.gstate.current.text.tm = m;
                            if let Some(PdfVal::Str(bytes)) = s {
                                self.show_bytes(&bytes);
                            }
                        }
                        Op::DoXObject => {
                            if let Some(PdfVal::Name(n)) = ops.pop() {
                                if let Some(form_bytes) = self.forms.get(&n).cloned() {
                                    self.execute_stream(&form_bytes, depth + 1);
                                }
                            }
                        }
                        Op::Unknown => {}
                    }
                    ops.clear();
                }
            }
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let corpus = build_corpus();
    let badge = decompress_to_vec_zlib(&corpus.form_badge_flate).unwrap_or_default();
    let gear = decompress_to_vec_zlib(&corpus.form_gear_flate).unwrap_or_default();
    let page1 = decompress_to_vec_zlib(&corpus.page1_flate).unwrap_or_default();
    let page2 = decompress_to_vec_zlib(&corpus.page2_flate).unwrap_or_default();

    let mut vm = PdfVm::new();
    vm.forms.insert(NameBuf::from_slice(b"Badge"), badge);
    vm.forms.insert(NameBuf::from_slice(b"Gear"), gear);

    vm.execute_stream(&page1, 0);
    let h1 = xxh3_64(&vm.canvas.pixels);

    // Reset canvas for page 2
    vm.canvas.pixels.fill(255);
    vm.execute_stream(&page2, 0);
    let h2 = xxh3_64(&vm.canvas.pixels);

    if vm.gstate.stack.len() != 0 || vm.glyphs_drawn == 0 || vm.paths_painted == 0 {
        return 0xDEAD_0001;
    }

    let mut final_buf = [0u8; 40];
    final_buf[0..8].copy_from_slice(&h1.to_le_bytes());
    final_buf[8..16].copy_from_slice(&h2.to_le_bytes());
    final_buf[16..24].copy_from_slice(&vm.ops_executed.to_le_bytes());
    final_buf[24..32].copy_from_slice(&vm.glyphs_drawn.to_le_bytes());
    final_buf[32..40].copy_from_slice(&vm.paths_painted.to_le_bytes());
    xxh3_64(&final_buf)
}
