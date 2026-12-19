use libm::{cosf, sinf};

pub const WIDTH: usize = 96;
pub const HEIGHT: usize = 96;
pub const N_PX: usize = WIDTH * HEIGHT;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ObuType {
    SequenceHeader = 1,
    TemporalDelimiter = 2,
    FrameHeader = 3,
    TileGroup = 4,
}

#[derive(Clone)]
pub struct SequenceHeader {
    pub seq_profile: u8,
    pub max_width: u32,
    pub max_height: u32,
    pub bit_depth: u8,
    pub enable_cdef: bool,
    pub enable_restoration: bool,
}

#[derive(Clone)]
pub struct CdefParams {
    pub damping: u8,
    pub bits: u8,
    pub y_pri_strength: [u8; 8],
    pub y_sec_strength: [u8; 8],
    pub uv_pri_strength: [u8; 8],
    pub uv_sec_strength: [u8; 8],
}

#[derive(Clone)]
pub struct WienerParams {
    pub unit_size: usize,
    pub y_taps: [i16; 3],
    pub uv_taps: [i16; 3],
}

#[derive(Clone)]
pub struct FrameHeader {
    pub width: usize,
    pub height: usize,
    pub cdef: CdefParams,
    pub wiener: WienerParams,
}

pub struct YuvFrame {
    pub y: Vec<u8>,
    pub cb: Vec<u8>,
    pub cr: Vec<u8>,
}

struct BitWriter {
    bytes: Vec<u8>,
    cur: u8,
    bit_pos: u8,
}

impl BitWriter {
    fn new() -> Self {
        Self { bytes: Vec::new(), cur: 0, bit_pos: 0 }
    }

    fn write_bits(&mut self, val: u32, n: u8) {
        for i in (0..n).rev() {
            let b = ((val >> i) & 1) as u8;
            self.cur = (self.cur << 1) | b;
            self.bit_pos += 1;
            if self.bit_pos == 8 {
                self.bytes.push(self.cur);
                self.cur = 0;
                self.bit_pos = 0;
            }
        }
    }

    fn finish(mut self) -> Vec<u8> {
        if self.bit_pos > 0 {
            self.cur <<= 8 - self.bit_pos;
            self.bytes.push(self.cur);
        }
        self.bytes
    }
}

struct BitReader<'a> {
    bytes: &'a [u8],
    byte_pos: usize,
    bit_pos: u8,
}

impl<'a> BitReader<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, byte_pos: 0, bit_pos: 0 }
    }

    fn read_bits(&mut self, n: u8) -> u32 {
        let mut acc = 0u32;
        for _ in 0..n {
            let b = if self.byte_pos < self.bytes.len() {
                (self.bytes[self.byte_pos] >> (7 - self.bit_pos)) & 1
            } else {
                0
            };
            acc = (acc << 1) | (b as u32);
            self.bit_pos += 1;
            if self.bit_pos == 8 {
                self.bit_pos = 0;
                self.byte_pos += 1;
            }
        }
        acc
    }
}

fn write_leb128(out: &mut Vec<u8>, mut val: usize) {
    loop {
        let mut b = (val & 0x7F) as u8;
        val >>= 7;
        if val != 0 {
            b |= 0x80;
        }
        out.push(b);
        if val == 0 {
            break;
        }
    }
}

fn read_leb128(data: &[u8], pos: &mut usize) -> usize {
    let mut val = 0usize;
    let mut shift = 0u32;
    while *pos < data.len() {
        let b = data[*pos];
        *pos += 1;
        val |= ((b & 0x7F) as usize) << shift;
        if (b & 0x80) == 0 {
            break;
        }
        shift += 7;
    }
    val
}

fn push_obu(stream: &mut Vec<u8>, obu_type: ObuType, payload: &[u8]) {
    let header = ((obu_type as u8) << 3) | 0x02; // obu_has_size_field = 1
    stream.push(header);
    write_leb128(stream, payload.len());
    stream.extend_from_slice(payload);
}

pub fn synthesize_clean_and_ringing_frames() -> (YuvFrame, YuvFrame) {
    let mut clean_y = vec![0u8; N_PX];
    let mut clean_cb = vec![0u8; N_PX];
    let mut clean_cr = vec![0u8; N_PX];

    for y in 0..HEIGHT {
        let fy = y as f32;
        for x in 0..WIDTH {
            let fx = x as f32;
            let p = y * WIDTH + x;

            // Directional edges + curved contours + smooth gradients (ideal for CDEF + Wiener)
            let mut luma = 110.0 + 30.0 * sinf(fx * 0.06 + fy * 0.04);
            // 45-degree bar
            if (fx - fy).abs() < 6.0 {
                luma += 55.0;
            }
            // 22.5-degree edge
            if fx * 0.3827 + fy * 0.9239 > 64.0 && fx * 0.3827 + fy * 0.9239 < 74.0 {
                luma -= 45.0;
            }
            // Horizontal band
            if y >= 14 && y <= 24 && x >= 10 && x <= 82 {
                luma = 195.0 - 0.5 * fx;
            }
            // Circle
            let dx = fx - 66.0;
            let dy = fy - 28.0;
            if dx * dx + dy * dy < 196.0 {
                luma = 64.0 + 25.0 * cosf(dx * 0.2);
            }

            let cb = 128.0 + 26.0 * sinf(fx * 0.05) + if (fx - fy).abs() < 6.0 { -18.0 } else { 8.0 };
            let cr = 128.0 + 24.0 * cosf(fy * 0.05) + if y >= 14 && y <= 24 { 20.0 } else { -6.0 };

            clean_y[p] = luma.clamp(16.0, 235.0) as u8;
            clean_cb[p] = cb.clamp(16.0, 240.0) as u8;
            clean_cr[p] = cr.clamp(16.0, 240.0) as u8;
        }
    }

    // Add simulated 8x8 DCT ringing + block boundary quantization artifacts
    let mut noisy_y = vec![0u8; N_PX];
    let mut noisy_cb = vec![0u8; N_PX];
    let mut noisy_cr = vec![0u8; N_PX];

    for y in 0..HEIGHT {
        for x in 0..WIDTH {
            let p = y * WIDTH + x;
            let h = ((x * 73856093) ^ (y * 19349663) ^ 0x5A17) & 0xFF;
            // Ringing ripple near edges + block-edge quantization noise
            let ring_y = if (x % 8 == 0) || (y % 8 == 0) {
                ((h % 13) as i32) - 6
            } else {
                ((h % 11) as i32) - 5
            };
            let ring_c = ((h % 7) as i32) - 3;

            noisy_y[p] = (clean_y[p] as i32 + ring_y).clamp(0, 255) as u8;
            noisy_cb[p] = (clean_cb[p] as i32 + ring_c).clamp(0, 255) as u8;
            noisy_cr[p] = (clean_cr[p] as i32 - ring_c).clamp(0, 255) as u8;
        }
    }

    (
        YuvFrame { y: clean_y, cb: clean_cb, cr: clean_cr },
        YuvFrame { y: noisy_y, cb: noisy_cb, cr: noisy_cr },
    )
}

pub fn encode_avif_obu_stream(reconstructed: &YuvFrame) -> Vec<u8> {
    let mut stream = Vec::with_capacity(N_PX * 3 + 128);

    // 1. OBU_TEMPORAL_DELIMITER (empty payload)
    push_obu(&mut stream, ObuType::TemporalDelimiter, &[]);

    // 2. OBU_SEQUENCE_HEADER
    let mut seq = BitWriter::new();
    seq.write_bits(0, 3); // seq_profile = Main (0)
    seq.write_bits(1, 1); // still_picture = 1
    seq.write_bits(7, 4); // frame_width_bits - 1
    seq.write_bits(7, 4); // frame_height_bits - 1
    seq.write_bits((WIDTH - 1) as u32, 8);
    seq.write_bits((HEIGHT - 1) as u32, 8);
    seq.write_bits(0, 1); // high_bitdepth = 0 (8-bit)
    seq.write_bits(1, 1); // enable_cdef = 1
    seq.write_bits(1, 1); // enable_restoration = 1
    push_obu(&mut stream, ObuType::SequenceHeader, &seq.finish());

    // 3. OBU_FRAME_HEADER (CDEF + Wiener parameters)
    let mut fh = BitWriter::new();
    fh.write_bits(WIDTH as u32, 12);
    fh.write_bits(HEIGHT as u32, 12);
    // CDEF: damping=4 (stored as damping-3 = 1), bits=2 (4 presets)
    fh.write_bits(1, 2);
    fh.write_bits(2, 2);
    let y_pri = [20u8, 12, 28, 16, 8, 24, 32, 14];
    let y_sec = [4u8, 2, 4, 2, 1, 4, 4, 2];
    let uv_pri = [12u8, 8, 16, 10, 6, 14, 18, 8];
    let uv_sec = [2u8, 1, 2, 2, 1, 2, 4, 1];
    for i in 0..4 {
        fh.write_bits(y_pri[i] as u32, 6);
        fh.write_bits(y_sec[i] as u32, 3);
        fh.write_bits(uv_pri[i] as u32, 6);
        fh.write_bits(uv_sec[i] as u32, 3);
    }
    // Loop Restoration: Wiener default 7-tap coeffs [-4, 12, -24] (biased +32 for 6-bit encode)
    fh.write_bits(1, 2); // lr_type = RESTORE_WIENER
    fh.write_bits(((-4 + 32) as u32), 6);
    fh.write_bits(((12 + 32) as u32), 6);
    fh.write_bits(((-24 + 32) as u32), 6);
    fh.write_bits(((-2 + 32) as u32), 6);
    fh.write_bits(((8 + 32) as u32), 6);
    fh.write_bits(((-18 + 32) as u32), 6);
    push_obu(&mut stream, ObuType::FrameHeader, &fh.finish());

    // 4. OBU_TILE_GROUP (reconstructed YCbCr plane payload)
    let mut tile = Vec::with_capacity(N_PX * 3 + 1);
    tile.push(0); // tile_start_and_end_present_flag = 0
    tile.extend_from_slice(&reconstructed.y);
    tile.extend_from_slice(&reconstructed.cb);
    tile.extend_from_slice(&reconstructed.cr);
    push_obu(&mut stream, ObuType::TileGroup, &tile);

    stream
}

pub fn parse_avif_obu_stream(stream: &[u8]) -> Option<(SequenceHeader, FrameHeader, YuvFrame)> {
    let mut pos = 0usize;
    let mut seq_opt: Option<SequenceHeader> = None;
    let mut fh_opt: Option<FrameHeader> = None;
    let mut frame_opt: Option<YuvFrame> = None;

    while pos < stream.len() {
        let hdr = stream[pos];
        pos += 1;
        let obu_type = (hdr >> 3) & 0x0F;
        let has_size = (hdr & 0x02) != 0;
        let sz = if has_size { read_leb128(stream, &mut pos) } else { stream.len() - pos };
        if pos + sz > stream.len() {
            return None;
        }
        let payload = &stream[pos..pos + sz];
        pos += sz;

        match obu_type {
            1 => {
                let mut br = BitReader::new(payload);
                let seq_profile = br.read_bits(3) as u8;
                let _still = br.read_bits(1);
                let w_bits = (br.read_bits(4) + 1) as u8;
                let h_bits = (br.read_bits(4) + 1) as u8;
                let max_width = br.read_bits(w_bits) + 1;
                let max_height = br.read_bits(h_bits) + 1;
                let bit_depth = if br.read_bits(1) == 0 { 8 } else { 10 };
                let enable_cdef = br.read_bits(1) != 0;
                let enable_restoration = br.read_bits(1) != 0;
                seq_opt = Some(SequenceHeader {
                    seq_profile,
                    max_width,
                    max_height,
                    bit_depth,
                    enable_cdef,
                    enable_restoration,
                });
            }
            3 => {
                let mut br = BitReader::new(payload);
                let width = br.read_bits(12) as usize;
                let height = br.read_bits(12) as usize;
                let damping = (br.read_bits(2) + 3) as u8;
                let bits = br.read_bits(2) as u8;
                let mut y_pri = [0u8; 8];
                let mut y_sec = [0u8; 8];
                let mut uv_pri = [0u8; 8];
                let mut uv_sec = [0u8; 8];
                for i in 0..4 {
                    y_pri[i] = br.read_bits(6) as u8;
                    y_sec[i] = br.read_bits(3) as u8;
                    uv_pri[i] = br.read_bits(6) as u8;
                    uv_sec[i] = br.read_bits(3) as u8;
                }
                let _lr_type = br.read_bits(2);
                let y0 = br.read_bits(6) as i16 - 32;
                let y1 = br.read_bits(6) as i16 - 32;
                let y2 = br.read_bits(6) as i16 - 32;
                let uv0 = br.read_bits(6) as i16 - 32;
                let uv1 = br.read_bits(6) as i16 - 32;
                let uv2 = br.read_bits(6) as i16 - 32;

                fh_opt = Some(FrameHeader {
                    width,
                    height,
                    cdef: CdefParams {
                        damping,
                        bits,
                        y_pri_strength: y_pri,
                        y_sec_strength: y_sec,
                        uv_pri_strength: uv_pri,
                        uv_sec_strength: uv_sec,
                    },
                    wiener: WienerParams {
                        unit_size: 48,
                        y_taps: [y0, y1, y2],
                        uv_taps: [uv0, uv1, uv2],
                    },
                });
            }
            4 => {
                if payload.len() >= 1 + 3 * N_PX {
                    let data = &payload[1..];
                    frame_opt = Some(YuvFrame {
                        y: data[0..N_PX].to_vec(),
                        cb: data[N_PX..2 * N_PX].to_vec(),
                        cr: data[2 * N_PX..3 * N_PX].to_vec(),
                    });
                }
            }
            _ => {}
        }
    }

    Some((seq_opt?, fh_opt?, frame_opt?))
}
