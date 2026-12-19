use crate::adam7::encode_adam7_filtered;
use crate::png_chunks::{write_chunk, PNG_SIG};
use crate::unfilter::blend_rect_relaxed;
use miniz_oxide::deflate::compress_to_vec_zlib;

pub const CANVAS_W: usize = 80;
pub const CANVAS_H: usize = 80;

pub const DISPOSE_NONE: u8 = 0;
pub const DISPOSE_BACKGROUND: u8 = 1;
pub const DISPOSE_PREVIOUS: u8 = 2;

pub const BLEND_SOURCE: u8 = 0;
pub const BLEND_OVER: u8 = 1;

pub struct FrameSpec {
    pub x: usize,
    pub y: usize,
    pub w: usize,
    pub h: usize,
    pub dispose_op: u8,
    pub blend_op: u8,
    pub rgba: Vec<u8>,
}

pub struct SynthApng {
    pub bytes: Vec<u8>,
    pub expected_frames: Vec<Vec<u8>>,
}

fn gen_frame_pixels(frame_idx: usize, w: usize, h: usize) -> Vec<u8> {
    let mut rgba = vec![0u8; w * h * 4];
    for y in 0..h {
        for x in 0..w {
            let i = (y * w + x) * 4;
            match frame_idx {
                0 => {
                    // Rich opaque backdrop with checkerboard + radial disc
                    let dx = x as i32 - (w as i32 / 2);
                    let dy = y as i32 - (h as i32 / 2);
                    let r2 = dx * dx + dy * dy;
                    let chk = (((x >> 3) ^ (y >> 3)) & 1) as u8;
                    rgba[i] = 40 + chk * 35 + ((x * 2) as u8);
                    rgba[i + 1] = 60 + ((y * 2) as u8);
                    rgba[i + 2] = if r2 < 625 { 210 } else { 90 + chk * 25 };
                    rgba[i + 3] = 255;
                }
                1 => {
                    // Semi-transparent ring sprite
                    let dx = x as i32 - (w as i32 / 2);
                    let dy = y as i32 - (h as i32 / 2);
                    let r2 = dx * dx + dy * dy;
                    let alpha = if r2 < 400 && r2 > 100 { 180 } else if r2 <= 100 { 96 } else { 0 };
                    rgba[i] = 240;
                    rgba[i + 1] = (120 + x * 2) as u8;
                    rgba[i + 2] = 45;
                    rgba[i + 3] = alpha;
                }
                2 => {
                    // Translucent cyan gradient bar
                    rgba[i] = 30;
                    rgba[i + 1] = (160 + y * 2).min(255) as u8;
                    rgba[i + 2] = 235;
                    rgba[i + 3] = if (x + y) % 3 == 0 { 160 } else { 110 };
                }
                3 => {
                    // Opaque SOURCE-blend emblem patch
                    rgba[i] = (200 - x * 3).max(40) as u8;
                    rgba[i + 1] = (80 + y * 4).min(255) as u8;
                    rgba[i + 2] = 175;
                    rgba[i + 3] = 255;
                }
                _ => {
                    // Final semi-transparent wave overlay
                    let band = ((x * 3 + y * 5) % 29) as u8;
                    rgba[i] = 220;
                    rgba[i + 1] = 210;
                    rgba[i + 2] = 70 + band * 4;
                    rgba[i + 3] = 128;
                }
            }
        }
    }
    rgba
}

fn push_fctl(buf: &mut Vec<u8>, seq: u32, f: &FrameSpec, delay_num: u16) {
    let mut data = Vec::with_capacity(26);
    data.extend_from_slice(&seq.to_be_bytes());
    data.extend_from_slice(&(f.w as u32).to_be_bytes());
    data.extend_from_slice(&(f.h as u32).to_be_bytes());
    data.extend_from_slice(&(f.x as u32).to_be_bytes());
    data.extend_from_slice(&(f.y as u32).to_be_bytes());
    data.extend_from_slice(&delay_num.to_be_bytes());
    data.extend_from_slice(&100u16.to_be_bytes());
    data.push(f.dispose_op);
    data.push(f.blend_op);
    write_chunk(buf, b"fcTL", &data);
}

pub fn build_test_apng() -> SynthApng {
    let specs = vec![
        FrameSpec {
            x: 0,
            y: 0,
            w: CANVAS_W,
            h: CANVAS_H,
            dispose_op: DISPOSE_NONE,
            blend_op: BLEND_SOURCE,
            rgba: gen_frame_pixels(0, CANVAS_W, CANVAS_H),
        },
        FrameSpec {
            x: 16,
            y: 16,
            w: 48,
            h: 48,
            dispose_op: DISPOSE_PREVIOUS,
            blend_op: BLEND_OVER,
            rgba: gen_frame_pixels(1, 48, 48),
        },
        FrameSpec {
            x: 20,
            y: 20,
            w: 40,
            h: 40,
            dispose_op: DISPOSE_BACKGROUND,
            blend_op: BLEND_OVER,
            rgba: gen_frame_pixels(2, 40, 40),
        },
        FrameSpec {
            x: 24,
            y: 24,
            w: 32,
            h: 32,
            dispose_op: DISPOSE_NONE,
            blend_op: BLEND_SOURCE,
            rgba: gen_frame_pixels(3, 32, 32),
        },
        FrameSpec {
            x: 8,
            y: 8,
            w: 64,
            h: 64,
            dispose_op: DISPOSE_NONE,
            blend_op: BLEND_OVER,
            rgba: gen_frame_pixels(4, 64, 64),
        },
    ];

    let mut bytes = Vec::with_capacity(32768);
    bytes.extend_from_slice(&PNG_SIG);

    // IHDR: 80x80 RGBA8, compression=0, filter=0, interlace=1 (Adam7!)
    let mut ihdr = Vec::with_capacity(13);
    ihdr.extend_from_slice(&(CANVAS_W as u32).to_be_bytes());
    ihdr.extend_from_slice(&(CANVAS_H as u32).to_be_bytes());
    ihdr.push(8); // bit depth
    ihdr.push(6); // color type RGBA
    ihdr.push(0);
    ihdr.push(0);
    ihdr.push(1); // Adam7 interlaced
    write_chunk(&mut bytes, b"IHDR", &ihdr);

    // acTL: num_frames=5, num_plays=0
    let mut actl = Vec::with_capacity(8);
    actl.extend_from_slice(&(specs.len() as u32).to_be_bytes());
    actl.extend_from_slice(&0u32.to_be_bytes());
    write_chunk(&mut bytes, b"acTL", &actl);

    let mut seq = 0u32;
    let mut canvas = vec![0u8; CANVAS_W * CANVAS_H * 4];
    let mut prev_canvas = vec![0u8; CANVAS_W * CANVAS_H * 4];
    let mut expected_frames = Vec::with_capacity(specs.len());

    for (idx, f) in specs.iter().enumerate() {
        push_fctl(&mut bytes, seq, f, 10 + idx as u16 * 5);
        seq += 1;

        let filtered = encode_adam7_filtered(&f.rgba, f.w, f.h);
        let compressed = compress_to_vec_zlib(&filtered, 6);

        if idx == 0 {
            write_chunk(&mut bytes, b"IDAT", &compressed);
        } else {
            let mut fdat = Vec::with_capacity(4 + compressed.len());
            fdat.extend_from_slice(&seq.to_be_bytes());
            fdat.extend_from_slice(&compressed);
            seq += 1;
            write_chunk(&mut bytes, b"fdAT", &fdat);
        }

        if f.dispose_op == DISPOSE_PREVIOUS {
            prev_canvas.copy_from_slice(&canvas);
        }
        unsafe {
            blend_rect_relaxed(&mut canvas, CANVAS_W, &f.rgba, f.x, f.y, f.w, f.h, f.blend_op);
        }
        expected_frames.push(canvas.clone());

        match f.dispose_op {
            DISPOSE_BACKGROUND => {
                for y in 0..f.h {
                    let row = ((f.y + y) * CANVAS_W + f.x) * 4;
                    canvas[row..row + f.w * 4].fill(0);
                }
            }
            DISPOSE_PREVIOUS => {
                canvas.copy_from_slice(&prev_canvas);
            }
            _ => {}
        }
    }

    write_chunk(&mut bytes, b"IEND", &[]);
    SynthApng {
        bytes,
        expected_frames,
    }
}
