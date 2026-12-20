/// Deterministic multi-domain benchmark payload synthesizer & checksum utilities.

struct XorShift64(u64);

impl XorShift64 {
    fn new(seed: u64) -> Self {
        Self(seed)
    }

    #[inline]
    fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }

    #[inline]
    fn next_u32(&mut self) -> u32 {
        (self.next_u64() >> 32) as u32
    }
}

fn push_bytes(buf: &mut [u8], pos: &mut usize, src: &[u8]) {
    let mut i = 0usize;
    while i < src.len() && *pos < buf.len() {
        buf[*pos] = src[i];
        *pos += 1;
        i += 1;
    }
}

fn push_u32_dec(buf: &mut [u8], pos: &mut usize, mut v: u32) {
    let mut tmp = [0u8; 10];
    let mut len = 0usize;
    if v == 0 {
        tmp[0] = b'0';
        len = 1;
    } else {
        while v > 0 {
            tmp[len] = b'0' + (v % 10) as u8;
            v /= 10;
            len += 1;
        }
    }
    while len > 0 {
        len -= 1;
        if *pos < buf.len() {
            buf[*pos] = tmp[len];
            *pos += 1;
        }
    }
}

/// Payload 0: Structured JSON/telemetry event logs (high match & rep-distance density)
pub fn generate_telemetry_json(buf: &mut [u8], target_len: usize) -> usize {
    let services: [&[u8]; 6] = [
        b"edge-router-us",
        b"wasm-worker-eu",
        b"cache-shard-04",
        b"ingest-pipeline",
        b"auth-verifier",
        b"metrics-collector",
    ];
    let levels: [&[u8]; 4] = [b"INFO", b"WARN", b"DEBUG", b"TRACE"];
    let paths: [&[u8]; 5] = [
        b"/v1/compile/module",
        b"/v1/telemetry/batch",
        b"/v1/storage/snapshot",
        b"/v1/auth/verify",
        b"/v1/health/check",
    ];

    let mut rng = XorShift64::new(0x517C_C1B7_2722_0A95);
    let mut pos = 0usize;
    let limit = if target_len < buf.len() { target_len } else { buf.len() };
    let mut seq = 1000u32;

    while pos + 160 < limit {
        let svc = services[(rng.next_u32() as usize) % services.len()];
        let lvl = levels[(rng.next_u32() as usize) % levels.len()];
        let path = paths[(rng.next_u32() as usize) % paths.len()];
        let status = match rng.next_u32() % 8 {
            0 => 201,
            1 => 204,
            2 => 304,
            3 => 429,
            _ => 200,
        };
        let latency = 120 + (rng.next_u32() % 4800);
        let bytes = 512 + (rng.next_u32() % 16384);

        push_bytes(buf, &mut pos, b"{\"seq\":");
        push_u32_dec(buf, &mut pos, seq);
        push_bytes(buf, &mut pos, b",\"svc\":\"");
        push_bytes(buf, &mut pos, svc);
        push_bytes(buf, &mut pos, b"\",\"lvl\":\"");
        push_bytes(buf, &mut pos, lvl);
        push_bytes(buf, &mut pos, b"\",\"path\":\"");
        push_bytes(buf, &mut pos, path);
        push_bytes(buf, &mut pos, b"\",\"status\":");
        push_u32_dec(buf, &mut pos, status);
        push_bytes(buf, &mut pos, b",\"us\":");
        push_u32_dec(buf, &mut pos, latency);
        push_bytes(buf, &mut pos, b",\"bytes\":");
        push_u32_dec(buf, &mut pos, bytes);
        push_bytes(buf, &mut pos, b"}\n");

        seq += 1;
    }
    pos
}

/// Payload 1: Binary telemetry frames with 16-byte aligned structs & periodic delta patterns
/// Exercises `lp` position alignment and matched-literal modeling.
pub fn generate_binary_frames(buf: &mut [u8], target_len: usize) -> usize {
    let mut rng = XorShift64::new(0xD1B5_4A32_D192_ED03);
    let limit = if target_len < buf.len() { target_len } else { buf.len() };
    let mut pos = 0usize;
    let mut acc0: u32 = 0x1020_3000;
    let mut acc1: u32 = 0x0040_0080;
    let mut frame: u32 = 0;

    while pos + 16 <= limit {
        // Header magic + channel id
        buf[pos] = 0xAA;
        buf[pos + 1] = 0x55;
        buf[pos + 2] = (frame & 0x07) as u8;
        buf[pos + 3] = if (frame & 0x0F) == 0 { 0x80 } else { 0x01 };

        // Slowly varying 32-bit counters (exercises matched literal bit contexts)
        acc0 = acc0.wrapping_add((rng.next_u32() & 0x3F) + 4);
        acc1 = acc1.wrapping_add((rng.next_u32() & 0x0F).wrapping_sub(7));

        buf[pos + 4] = (acc0 & 0xFF) as u8;
        buf[pos + 5] = ((acc0 >> 8) & 0xFF) as u8;
        buf[pos + 6] = ((acc0 >> 16) & 0xFF) as u8;
        buf[pos + 7] = ((acc0 >> 24) & 0xFF) as u8;

        buf[pos + 8] = (acc1 & 0xFF) as u8;
        buf[pos + 9] = ((acc1 >> 8) & 0xFF) as u8;
        buf[pos + 10] = ((acc1 >> 16) & 0xFF) as u8;
        buf[pos + 11] = ((acc1 >> 24) & 0xFF) as u8;

        // Periodic template or run-length payload
        let mode = frame & 3;
        if mode == 0 {
            buf[pos + 12] = 0x00;
            buf[pos + 13] = 0xFF;
            buf[pos + 14] = 0x00;
            buf[pos + 15] = 0xFF;
        } else if mode == 1 {
            let v = (rng.next_u32() & 0x03) as u8;
            buf[pos + 12] = 0x10 + v;
            buf[pos + 13] = 0x20 + v;
            buf[pos + 14] = 0x30 + v;
            buf[pos + 15] = 0x40 + v;
        } else {
            let r = rng.next_u32();
            buf[pos + 12] = (r & 0xFF) as u8;
            buf[pos + 13] = ((r >> 8) & 0xFF) as u8;
            buf[pos + 14] = 0x00;
            buf[pos + 15] = 0x00;
        }

        pos += 16;
        frame += 1;
    }
    pos
}

/// Payload 2: Mixed source-like text, overlapping RLE runs, and high-entropy bursts
/// Exercises long distances, overlapping `dist < len` copies, and incompressible literals.
pub fn generate_mixed_corpus(buf: &mut [u8], target_len: usize) -> usize {
    let fragments: [&[u8]; 8] = [
        b"fn compress_block(window: &[u8], pos: usize) -> Match {\n",
        b"    let mut best = Match { len: 0, dist: 0 };\n",
        b"    for depth in 0..MAX_CHAIN_DEPTH {\n",
        b"        if cand < limit { break; }\n",
        b"        let score = eval_bit_price(models, state, dist);\n",
        b"        if score < best_score { best_score = score; }\n",
        b"    }\n    best\n}\n",
        b"/* LZMA 11-bit probability model & 12-state context FSM */\n",
    ];

    let mut rng = XorShift64::new(0x9E37_79B9_7F4A_7C15);
    let limit = if target_len < buf.len() { target_len } else { buf.len() };
    let mut pos = 0usize;
    let mut block = 0u32;

    while pos + 128 < limit {
        match block % 5 {
            0 | 1 | 2 => {
                // Code-like text with occasional single-byte mutations
                let frag = fragments[(rng.next_u32() as usize) % fragments.len()];
                let start = pos;
                push_bytes(buf, &mut pos, frag);
                if pos > start + 8 && (rng.next_u32() & 3) == 0 {
                    let mut_idx = start + ((rng.next_u32() as usize) % (pos - start - 1));
                    buf[mut_idx] = b'a' + ((rng.next_u32() % 26) as u8);
                }
            }
            3 => {
                // Periodic pattern with period 3..7 (forces overlapping dist < len matches!)
                let period = 3 + ((rng.next_u32() as usize) % 5);
                let run_len = 24 + ((rng.next_u32() as usize) % 64);
                let mut pat = [0u8; 8];
                let mut p = 0usize;
                while p < period {
                    pat[p] = b'A' + ((rng.next_u32() % 26) as u8);
                    p += 1;
                }
                let mut k = 0usize;
                while k < run_len && pos < limit {
                    buf[pos] = pat[k % period];
                    pos += 1;
                    k += 1;
                }
            }
            _ => {
                // High-entropy burst (forces raw literal coding & probability adaptation)
                let burst = 32 + ((rng.next_u32() as usize) % 48);
                let mut k = 0usize;
                while k < burst && pos < limit {
                    buf[pos] = (rng.next_u32() & 0xFF) as u8;
                    pos += 1;
                    k += 1;
                }
            }
        }
        block += 1;
    }
    pos
}

#[inline]
pub fn fnv1a_update(mut h: u64, data: &[u8]) -> u64 {
    let mut i = 0usize;
    while i < data.len() {
        h ^= data[i] as u64;
        h = h.wrapping_mul(0x100_0000_01B3);
        i += 1;
    }
    h
}

pub fn crc32(data: &[u8]) -> u32 {
    let mut crc = 0xFFFF_FFFFu32;
    let mut i = 0usize;
    while i < data.len() {
        crc ^= data[i] as u32;
        let mut b = 0u32;
        while b < 8 {
            let mask = 0u32.wrapping_sub(crc & 1);
            crc = (crc >> 1) ^ (0xEDB8_8320 & mask);
            b += 1;
        }
        i += 1;
    }
    !crc
}
