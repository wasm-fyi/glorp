use glam::{Affine2, Vec2};
use rustc_hash::FxHashMap;

use crate::path::PdfPath;

#[derive(Clone, Copy, Debug)]
pub enum GlyphCmd {
    M(f32, f32),
    L(f32, f32),
    C(f32, f32, f32, f32, f32, f32),
    Z,
}

#[derive(Clone, Debug)]
pub struct Glyph {
    pub advance: f32, // in 1/1000 em units (PDF standard glyph space)
    pub cmds: Vec<GlyphCmd>,
}

pub struct FontFace {
    pub glyphs: FxHashMap<u8, Glyph>,
    pub kerning: FxHashMap<(u8, u8), f32>,
}

impl FontFace {
    pub fn build_default() -> Self {
        let mut glyphs = FxHashMap::default();
        let add = |glyphs: &mut FxHashMap<u8, Glyph>, ch: u8, adv: f32, cmds: Vec<GlyphCmd>| {
            glyphs.insert(ch, Glyph { advance: adv, cmds });
        };

        // Space
        add(&mut glyphs, b' ', 280.0, vec![]);

        // Stroke helper to build crisp geometric glyph boxes/bars in 1000-unit em square
        let rect_cmds = |x: f32, y: f32, w: f32, h: f32| -> Vec<GlyphCmd> {
            vec![
                GlyphCmd::M(x, y),
                GlyphCmd::L(x + w, y),
                GlyphCmd::L(x + w, y + h),
                GlyphCmd::L(x, y + h),
                GlyphCmd::Z,
            ]
        };

        // 'P'
        add(&mut glyphs, b'P', 620.0, vec![
            GlyphCmd::M(90.0, 0.0), GlyphCmd::L(90.0, 720.0), GlyphCmd::L(360.0, 720.0),
            GlyphCmd::C(540.0, 720.0, 560.0, 380.0, 360.0, 380.0),
            GlyphCmd::L(180.0, 380.0), GlyphCmd::L(180.0, 0.0), GlyphCmd::Z,
            GlyphCmd::M(180.0, 460.0), GlyphCmd::L(180.0, 640.0), GlyphCmd::L(350.0, 640.0),
            GlyphCmd::C(440.0, 640.0, 440.0, 460.0, 350.0, 460.0), GlyphCmd::Z,
        ]);

        // 'D'
        add(&mut glyphs, b'D', 680.0, vec![
            GlyphCmd::M(90.0, 0.0), GlyphCmd::L(90.0, 720.0), GlyphCmd::L(340.0, 720.0),
            GlyphCmd::C(610.0, 720.0, 610.0, 0.0, 340.0, 0.0), GlyphCmd::Z,
            GlyphCmd::M(180.0, 90.0), GlyphCmd::L(330.0, 90.0),
            GlyphCmd::C(500.0, 90.0, 500.0, 630.0, 330.0, 630.0),
            GlyphCmd::L(180.0, 630.0), GlyphCmd::Z,
        ]);

        // 'F'
        add(&mut glyphs, b'F', 580.0, vec![
            GlyphCmd::M(90.0, 0.0), GlyphCmd::L(90.0, 720.0), GlyphCmd::L(500.0, 720.0),
            GlyphCmd::L(500.0, 630.0), GlyphCmd::L(180.0, 630.0), GlyphCmd::L(180.0, 410.0),
            GlyphCmd::L(440.0, 410.0), GlyphCmd::L(440.0, 320.0), GlyphCmd::L(180.0, 320.0),
            GlyphCmd::L(180.0, 0.0), GlyphCmd::Z,
        ]);

        // 'E'
        add(&mut glyphs, b'E', 600.0, vec![
            GlyphCmd::M(90.0, 0.0), GlyphCmd::L(90.0, 720.0), GlyphCmd::L(510.0, 720.0),
            GlyphCmd::L(510.0, 630.0), GlyphCmd::L(180.0, 630.0), GlyphCmd::L(180.0, 410.0),
            GlyphCmd::L(450.0, 410.0), GlyphCmd::L(450.0, 320.0), GlyphCmd::L(180.0, 320.0),
            GlyphCmd::L(180.0, 90.0), GlyphCmd::L(510.0, 90.0), GlyphCmd::L(510.0, 0.0), GlyphCmd::Z,
        ]);

        // 'A'
        add(&mut glyphs, b'A', 660.0, vec![
            GlyphCmd::M(60.0, 0.0), GlyphCmd::L(290.0, 720.0), GlyphCmd::L(380.0, 720.0),
            GlyphCmd::L(600.0, 0.0), GlyphCmd::L(500.0, 0.0), GlyphCmd::L(440.0, 200.0),
            GlyphCmd::L(220.0, 200.0), GlyphCmd::L(160.0, 0.0), GlyphCmd::Z,
            GlyphCmd::M(250.0, 290.0), GlyphCmd::L(410.0, 290.0), GlyphCmd::L(330.0, 560.0), GlyphCmd::Z,
        ]);

        // 'V'
        add(&mut glyphs, b'V', 640.0, vec![
            GlyphCmd::M(60.0, 720.0), GlyphCmd::L(160.0, 720.0), GlyphCmd::L(320.0, 150.0),
            GlyphCmd::L(480.0, 720.0), GlyphCmd::L(580.0, 720.0), GlyphCmd::L(370.0, 0.0),
            GlyphCmd::L(270.0, 0.0), GlyphCmd::Z,
        ]);

        // 'O' & '0'
        let circle_o = vec![
            GlyphCmd::M(330.0, 0.0),
            GlyphCmd::C(560.0, 0.0, 580.0, 720.0, 330.0, 720.0),
            GlyphCmd::C(80.0, 720.0, 100.0, 0.0, 330.0, 0.0), GlyphCmd::Z,
            GlyphCmd::M(330.0, 100.0),
            GlyphCmd::C(200.0, 100.0, 200.0, 620.0, 330.0, 620.0),
            GlyphCmd::C(460.0, 620.0, 460.0, 100.0, 330.0, 100.0), GlyphCmd::Z,
        ];
        add(&mut glyphs, b'O', 660.0, circle_o.clone());
        add(&mut glyphs, b'0', 560.0, circle_o);

        // '1'
        add(&mut glyphs, b'1', 500.0, vec![
            GlyphCmd::M(220.0, 0.0), GlyphCmd::L(220.0, 580.0), GlyphCmd::L(130.0, 520.0),
            GlyphCmd::L(130.0, 610.0), GlyphCmd::L(240.0, 720.0), GlyphCmd::L(320.0, 720.0),
            GlyphCmd::L(320.0, 0.0), GlyphCmd::Z,
        ]);

        // '7'
        add(&mut glyphs, b'7', 540.0, vec![
            GlyphCmd::M(80.0, 720.0), GlyphCmd::L(470.0, 720.0), GlyphCmd::L(470.0, 630.0),
            GlyphCmd::L(230.0, 0.0), GlyphCmd::L(130.0, 0.0), GlyphCmd::L(360.0, 630.0),
            GlyphCmd::L(80.0, 630.0), GlyphCmd::Z,
        ]);

        // '.'
        add(&mut glyphs, b'.', 260.0, rect_cmds(80.0, 0.0, 100.0, 100.0));
        // '-'
        add(&mut glyphs, b'-', 340.0, rect_cmds(60.0, 300.0, 220.0, 90.0));

        // Procedural geometric outlines for remaining printable ASCII so every character renders richly
        for ch in 33u8..=126u8 {
            if glyphs.contains_key(&ch) {
                continue;
            }
            let h = ch.wrapping_mul(73).wrapping_add(19);
            let mut cmds = rect_cmds(80.0, 0.0, 90.0, 680.0);
            let mid_y = 220.0 + ((h & 3) as f32) * 80.0;
            cmds.extend(rect_cmds(170.0, mid_y, 260.0, 90.0));
            if (h & 4) != 0 {
                cmds.extend(rect_cmds(170.0, 590.0, 270.0, 90.0));
            }
            if (h & 8) != 0 {
                cmds.extend(rect_cmds(360.0, 0.0, 90.0, 590.0));
            } else {
                cmds.push(GlyphCmd::M(170.0, 120.0));
                cmds.push(GlyphCmd::C(440.0, 120.0, 460.0, 560.0, 170.0, 560.0));
                cmds.push(GlyphCmd::L(170.0, 470.0));
                cmds.push(GlyphCmd::C(340.0, 470.0, 340.0, 210.0, 170.0, 210.0));
                cmds.push(GlyphCmd::Z);
            }
            let adv = if ch.is_ascii_lowercase() { 510.0 } else { 580.0 };
            add(&mut glyphs, ch, adv, cmds);
        }

        let mut kerning = FxHashMap::default();
        kerning.insert((b'A', b'V'), -65.0);
        kerning.insert((b'V', b'A'), -65.0);
        kerning.insert((b'P', b'D'), -20.0);
        kerning.insert((b'1', b'.'), -40.0);
        kerning.insert((b'.', b'7'), -45.0);

        Self { glyphs, kerning }
    }

    pub fn emit_glyph_path(&self, ch: u8, tm_1000: Affine2, out: &mut PdfPath) -> f32 {
        let g = self.glyphs.get(&ch).or_else(|| self.glyphs.get(&b' '));
        let Some(glyph) = g else {
            return 280.0;
        };
        for &cmd in &glyph.cmds {
            match cmd {
                GlyphCmd::M(x, y) => out.move_to(tm_1000.transform_point2(Vec2::new(x, y))),
                GlyphCmd::L(x, y) => out.line_to(tm_1000.transform_point2(Vec2::new(x, y))),
                GlyphCmd::C(x1, y1, x2, y2, x3, y3) => out.curve_to(
                    tm_1000.transform_point2(Vec2::new(x1, y1)),
                    tm_1000.transform_point2(Vec2::new(x2, y2)),
                    tm_1000.transform_point2(Vec2::new(x3, y3)),
                ),
                GlyphCmd::Z => out.close(),
            }
        }
        glyph.advance
    }
}
