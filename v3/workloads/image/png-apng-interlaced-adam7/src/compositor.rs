use crate::adam7::decode_adam7_filtered;
use crate::apng_synth::{DISPOSE_BACKGROUND, DISPOSE_PREVIOUS};
use crate::png_chunks::parse_chunks;
use crate::slab_ffi::*;
use crate::unfilter::blend_rect_relaxed;
use miniz_oxide::inflate::decompress_to_vec_zlib;
use xxhash_rust::xxh3::xxh3_64;

#[derive(Clone, Copy)]
struct FrameControl {
    seq: u32,
    w: usize,
    h: usize,
    x: usize,
    y: usize,
    dispose_op: u8,
    blend_op: u8,
}

pub struct DecodedApngSummary {
    pub width: usize,
    pub height: usize,
    pub num_frames: usize,
    pub total_adam7_passes: usize,
    pub frames: Vec<Vec<u8>>,
    pub slab_digest: u64,
}

pub fn decode_and_composite_apng(apng_bytes: &[u8]) -> Result<DecodedApngSummary, &'static str> {
    let chunks = parse_chunks(apng_bytes)?;
    let mut width = 0usize;
    let mut height = 0usize;
    let mut actl_frames = 0usize;

    let mut cur_fctl: Option<FrameControl> = None;
    let mut expected_seq = 0u32;
    let mut idat_buf = Vec::new();
    let mut fdat_buf = Vec::new();

    struct EncodedFrame {
        fctl: FrameControl,
        zlib_data: Vec<u8>,
    }
    let mut encoded_frames: Vec<EncodedFrame> = Vec::new();

    for ch in chunks {
        match &ch.tag {
            b"IHDR" => {
                if ch.data.len() != 13 {
                    return Err("bad IHDR");
                }
                width = u32::from_be_bytes(ch.data[0..4].try_into().unwrap()) as usize;
                height = u32::from_be_bytes(ch.data[4..8].try_into().unwrap()) as usize;
                let interlaced = ch.data[12] == 1;
                if !interlaced {
                    return Err("expected Adam7 interlaced PNG");
                }
            }
            b"acTL" => {
                if ch.data.len() != 8 {
                    return Err("bad acTL");
                }
                actl_frames = u32::from_be_bytes(ch.data[0..4].try_into().unwrap()) as usize;
            }
            b"fcTL" => {
                if ch.data.len() != 26 {
                    return Err("bad fcTL");
                }
                // Flush previous frame if pending
                if let Some(prev_fc) = cur_fctl.take() {
                    if !idat_buf.is_empty() {
                        encoded_frames.push(EncodedFrame {
                            fctl: prev_fc,
                            zlib_data: core::mem::take(&mut idat_buf),
                        });
                    } else if !fdat_buf.is_empty() {
                        encoded_frames.push(EncodedFrame {
                            fctl: prev_fc,
                            zlib_data: core::mem::take(&mut fdat_buf),
                        });
                    }
                }
                let seq = u32::from_be_bytes(ch.data[0..4].try_into().unwrap());
                if seq != expected_seq {
                    return Err("fcTL seq mismatch");
                }
                expected_seq += 1;
                cur_fctl = Some(FrameControl {
                    seq,
                    w: u32::from_be_bytes(ch.data[4..8].try_into().unwrap()) as usize,
                    h: u32::from_be_bytes(ch.data[8..12].try_into().unwrap()) as usize,
                    x: u32::from_be_bytes(ch.data[12..16].try_into().unwrap()) as usize,
                    y: u32::from_be_bytes(ch.data[16..20].try_into().unwrap()) as usize,
                    dispose_op: ch.data[24],
                    blend_op: ch.data[25],
                });
            }
            b"IDAT" => {
                idat_buf.extend_from_slice(ch.data);
            }
            b"fdAT" => {
                if ch.data.len() < 4 {
                    return Err("bad fdAT");
                }
                let seq = u32::from_be_bytes(ch.data[0..4].try_into().unwrap());
                if seq != expected_seq {
                    return Err("fdAT seq mismatch");
                }
                expected_seq += 1;
                fdat_buf.extend_from_slice(&ch.data[4..]);
            }
            b"IEND" => {
                if let Some(prev_fc) = cur_fctl.take() {
                    if !idat_buf.is_empty() {
                        encoded_frames.push(EncodedFrame {
                            fctl: prev_fc,
                            zlib_data: core::mem::take(&mut idat_buf),
                        });
                    } else if !fdat_buf.is_empty() {
                        encoded_frames.push(EncodedFrame {
                            fctl: prev_fc,
                            zlib_data: core::mem::take(&mut fdat_buf),
                        });
                    }
                }
            }
            _ => {}
        }
    }

    if encoded_frames.len() != actl_frames || encoded_frames.is_empty() {
        return Err("frame count mismatch");
    }

    let canvas_bytes = (width * height * 4) as u32;
    let mut canvas = vec![0u8; canvas_bytes as usize];
    let mut frames_out = Vec::with_capacity(encoded_frames.len());
    let mut total_passes = 0usize;
    let mut slab_digest = 0u64;

    for ef in &encoded_frames {
        let zlen = ef.zlib_data.len() as u32;
        // Stage compressed zlib stream in $zlib_slab (memory 1) and read back
        let mut staged_z = vec![0u8; ef.zlib_data.len()];
        unsafe {
            slab_zlib_write_from_m0(0, ef.zlib_data.as_ptr() as u32, zlen);
            slab_zlib_read_to_m0(staged_z.as_mut_ptr() as u32, 0, zlen);
        }

        let inflated = decompress_to_vec_zlib(&staged_z).map_err(|_| "zlib inflate failed")?;

        // Stage inflated filtered scanlines in $zlib_slab at offset 65536
        let ilen = inflated.len() as u32;
        let mut staged_inf = vec![0u8; inflated.len()];
        unsafe {
            slab_zlib_write_from_m0(65536, inflated.as_ptr() as u32, ilen);
            slab_zlib_read_to_m0(staged_inf.as_mut_ptr() as u32, 65536, ilen);
        }

        let mut frame_rgba = vec![0u8; ef.fctl.w * ef.fctl.h * 4];
        let passes = decode_adam7_filtered(&staged_inf, ef.fctl.w, ef.fctl.h, &mut frame_rgba)?;
        total_passes += passes;

        // Manage APNG dispose_op in dedicated $frame_slab (memory 2)
        if ef.fctl.dispose_op == DISPOSE_PREVIOUS {
            unsafe {
                slab_frame_copy(PREV_SLAB_OFF, CANVAS_SLAB_OFF, canvas_bytes);
            }
        }

        unsafe {
            slab_frame_read_to_m0(canvas.as_mut_ptr() as u32, CANVAS_SLAB_OFF, canvas_bytes);
            blend_rect_relaxed(
                &mut canvas,
                width,
                &frame_rgba,
                ef.fctl.x,
                ef.fctl.y,
                ef.fctl.w,
                ef.fctl.h,
                ef.fctl.blend_op,
            );
            slab_frame_write_from_m0(CANVAS_SLAB_OFF, canvas.as_ptr() as u32, canvas_bytes);
            slab_digest ^= xxh3_64(&ef.fctl.seq.to_le_bytes())
                ^ slab_frame_hash(CANVAS_SLAB_OFF, canvas_bytes);
        }

        frames_out.push(canvas.clone());

        match ef.fctl.dispose_op {
            DISPOSE_BACKGROUND => unsafe {
                slab_frame_clear_rect(
                    CANVAS_SLAB_OFF,
                    width as u32,
                    ef.fctl.x as u32,
                    ef.fctl.y as u32,
                    ef.fctl.w as u32,
                    ef.fctl.h as u32,
                );
            },
            DISPOSE_PREVIOUS => unsafe {
                slab_frame_copy(CANVAS_SLAB_OFF, PREV_SLAB_OFF, canvas_bytes);
            },
            _ => {}
        }
    }

    Ok(DecodedApngSummary {
        width,
        height,
        num_frames: frames_out.len(),
        total_adam7_passes: total_passes,
        frames: frames_out,
        slab_digest,
    })
}
