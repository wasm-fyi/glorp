use miniz_oxide::deflate::compress_to_vec_zlib;

pub struct PdfPageCorpus {
    pub page1_flate: Vec<u8>,
    pub page2_flate: Vec<u8>,
    pub form_badge_flate: Vec<u8>,
    pub form_gear_flate: Vec<u8>,
}

pub fn build_corpus() -> PdfPageCorpus {
    // Form XObject /Badge: rounded shield + concentric stars + label
    let form_badge = br#"
q
0.12 0.24 0.56 rg
0.95 0.78 0.15 RG
2 w 1 J 1 j
0 20 m
0 35 15 45 30 45 c
45 45 60 35 60 20 c
60 5 45 -5 30 -5 c
15 -5 0 5 0 20 c
h B
0.95 0.78 0.15 rg
30 38 m 35 26 l 47 26 l 37 18 l 41 6 l 30 14 l 19 6 l 23 18 l 13 26 l 25 26 l h f*
Q
"#;

    // Form XObject /Gear: 8-tooth involute-like cubic gear clipped inside circle
    let mut form_gear = Vec::with_capacity(2048);
    form_gear.extend_from_slice(b"q\n/GSAlpha gs\n0.20 0.25 0.30 rg 0.08 0.10 0.12 RG 1.2 w\n");
    form_gear.extend_from_slice(b"0 0 m ");
    for k in 0..8 {
        let a0 = (k as f32) * core::f32::consts::TAU / 8.0;
        let a1 = a0 + 0.22;
        let a2 = a0 + 0.44;
        let a3 = a0 + 0.66;
        let r_in = 14.0f32;
        let r_out = 21.0f32;
        let p0x = a0.cos() * r_in;
        let p0y = a0.sin() * r_in;
        let p1x = a1.cos() * r_out;
        let p1y = a1.sin() * r_out;
        let p2x = a2.cos() * r_out;
        let p2y = a2.sin() * r_out;
        let p3x = a3.cos() * r_in;
        let p3y = a3.sin() * r_in;
        let line = if k == 0 {
            format!("{:.2} {:.2} m {:.2} {:.2} l {:.2} {:.2} l {:.2} {:.2} l\n", p0x, p0y, p1x, p1y, p2x, p2y, p3x, p3y)
        } else {
            format!("{:.2} {:.2} l {:.2} {:.2} l {:.2} {:.2} l {:.2} {:.2} l\n", p0x, p0y, p1x, p1y, p2x, p2y, p3x, p3y)
        };
        form_gear.extend_from_slice(line.as_bytes());
    }
    form_gear.extend_from_slice(b"h\n12 0 m 12 6.6 6.6 12 0 12 c -6.6 12 -12 6.6 -12 0 c -12 -6.6 -6.6 -12 0 -12 c 6.6 -12 12 -6.6 12 0 c h\nB*\nQ\n");

    // Page 1: Architectural & Vector Graphics Blueprint (PDF coordinate system mapped to 256x256)
    let mut page1 = Vec::with_capacity(4096);
    page1.extend_from_slice(br#"
% PDF 1.7 Page 1 Content Stream
q
1 0 0 -1 0 256 cm
0.97 0.98 0.99 rg
4 4 248 248 re f
% Blueprint grid with dashed strokes
q
0.78 0.85 0.92 RG
0.75 w
[4 3] 1 d
"#);
    for i in (16..=240).step_by(24) {
        let s = format!("{i} 12 m {i} 244 l S 12 {i} m 244 {i} l S\n");
        page1.extend_from_slice(s.as_bytes());
    }
    page1.extend_from_slice(br#"
Q
% Clipped cubic Bezier wave ribbons
q
24 30 208 110 re W n
/GSAlpha gs
0.10 0.45 0.78 rg
0.05 0.25 0.55 RG
1.5 w
20 95 m
75 30 135 160 236 65 c
236 145 l 20 145 l h B
0.85 0.30 0.15 k 0.10 K
0.15 0.65 0.30 0.05 k
20 118 m
90 60 v
170 155 240 85 y
240 150 l 20 150 l h f
Q
% Nested CTM rotations & Form XObjects
q
1 0 0 1 54 190 cm
0.866 0.5 -0.5 0.866 0 0 cm
/Badge Do
Q
q
1 0 0 1 178 192 cm
0.92 -0.38 0.38 0.92 0 0 cm
/Gear Do
Q
q
1 0 0 1 128 74 cm
1.15 0 0 1.15 0 0 cm
/Gear Do
Q
% Typography block
BT
/F1 18 Tf
0.10 0.12 0.18 rg
1 0 0 -1 18 28 Tm
14 TL
0.5 Tc
105 Tz
(PDF 1.7 VM) Tj
T*
/F1 13 Tf
[(Vector ) -140 (Raster ) 90 (Engine)] TJ
ET
Q
"#);

    // Page 2: Winding Rules, CMYK Bars, Dashed Curves, and Kerned Text
    let mut page2 = Vec::with_capacity(4096);
    page2.extend_from_slice(br#"
% PDF 1.7 Page 2 Content Stream
q
1 0 0 -1 0 256 cm
0.99 0.97 0.94 rg
8 8 240 240 re f
% Overlapping CMYK color swatches with alpha
q
/GSAlpha gs
0.85 0.05 0.15 0.0 k 40 30 70 70 re f
0.05 0.75 0.10 0.0 k 75 50 70 70 re f
0.05 0.15 0.85 0.0 k 55 75 70 70 re f
Q
% Even-odd vs Nonzero winding test polygons
q
0.20 0.55 0.45 rg
0.10 0.25 0.20 RG
1.8 w
185 80 m 225 80 l 225 120 l 185 120 l h
170 65 m 240 65 l 240 135 l 170 135 l h
b*
Q
% Circular clip with multi-stroke cubic curves
q
128 178 m
165 178 195 148 195 112 c
195 76 165 46 128 46 c
91 46 61 76 61 112 c
61 148 91 178 128 178 c
h W* n
[6 2 2 2] 0 d
2.2 w 2 J
0.70 0.15 0.35 RG
40 155 m 95 75 160 210 220 105 c S
0.15 0.40 0.70 RG
40 120 m 105 190 155 60 220 140 c S
Q
% Text matrix transformations (skew + scale + leading + char/word spacing)
BT
0.15 0.10 0.25 rg
0.80 0.25 0.15 RG
0.8 w
2 Tr
/F1 15 Tf
1 0.12 0 -1 22 212 Tm
16 TL
1.0 Tw
(AVOID \050CLIP\051 <HEX>!) Tj
T*
<5741534D20322E30> Tj
ET
Q
"#);

    PdfPageCorpus {
        page1_flate: compress_to_vec_zlib(&page1, 6),
        page2_flate: compress_to_vec_zlib(&page2, 6),
        form_badge_flate: compress_to_vec_zlib(form_badge, 6),
        form_gear_flate: compress_to_vec_zlib(&form_gear, 6),
    }
}
