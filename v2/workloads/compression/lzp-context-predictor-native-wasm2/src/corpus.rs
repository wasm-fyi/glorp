struct XorShift32 {
    state: u32,
}

impl XorShift32 {
    fn new(seed: u32) -> Self {
        Self {
            state: if seed == 0 { 0x6D2B_79F5 } else { seed },
        }
    }

    fn next(&mut self) -> u32 {
        let mut x = self.state;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.state = x;
        x
    }
}

#[inline(always)]
fn push_byte(out: &mut [u8], pos: &mut usize, limit: usize, b: u8) {
    if *pos < limit && *pos < out.len() {
        // SAFETY: *pos < out.len() checked above
        unsafe {
            *out.get_unchecked_mut(*pos) = b;
        }
        *pos += 1;
    }
}

fn push_bytes(out: &mut [u8], pos: &mut usize, limit: usize, s: &[u8]) {
    let mut i = 0;
    while i < s.len() && *pos < limit && *pos < out.len() {
        // SAFETY: i < s.len() and *pos < out.len()
        unsafe {
            *out.get_unchecked_mut(*pos) = *s.get_unchecked(i);
        }
        *pos += 1;
        i += 1;
    }
}

fn push_u32_dec(out: &mut [u8], pos: &mut usize, limit: usize, mut val: u32) {
    let mut tmp = [0u8; 10];
    let mut len = 0usize;
    if val == 0 {
        tmp[0] = b'0';
        len = 1;
    } else {
        while val > 0 && len < 10 {
            // SAFETY: len < 10
            unsafe {
                *tmp.get_unchecked_mut(len) = b'0' + (val % 10) as u8;
            }
            val /= 10;
            len += 1;
        }
    }
    while len > 0 {
        len -= 1;
        // SAFETY: len < 10
        let b = unsafe { *tmp.get_unchecked(len) };
        push_byte(out, pos, limit, b);
    }
}

pub fn generate_structured_text(out: &mut [u8], cap: usize, block_id: u32) -> usize {
    let limit = if cap < out.len() { cap } else { out.len() };
    let mut rng = XorShift32::new(0xA511_E9B3u32.wrapping_mul(block_id.wrapping_add(1)));
    let mut pos = 0usize;

    let methods: [&[u8]; 4] = [b"GET ", b"POST ", b"PUT ", b"DELETE "];
    let paths: [&[u8]; 6] = [
        b"/api/v1/telemetry/ingest",
        b"/api/v1/workers/heartbeat",
        b"/api/v1/compression/stats",
        b"/api/v1/cluster/topology",
        b"/api/v1/metrics/rollup",
        b"/api/v1/jobs/dispatch",
    ];
    let statuses: [&[u8]; 4] = [b" 200 ", b" 201 ", b" 204 ", b" 429 "];
    let regions: [&[u8]; 4] = [b"us-west-2", b"us-east-1", b"eu-central-1", b"ap-northeast-1"];

    let mut seq: u32 = 1000 + block_id * 100;
    while pos + 160 < limit {
        let mode = (block_id + (seq & 3)) % 3;
        if mode == 0 {
            push_bytes(out, &mut pos, limit, b"[2026-12-18T14:");
            push_u32_dec(out, &mut pos, limit, 10 + (seq % 49));
            push_bytes(out, &mut pos, limit, b":");
            push_u32_dec(out, &mut pos, limit, 10 + ((seq * 7) % 49));
            push_bytes(out, &mut pos, limit, b"Z] ");
            // SAFETY: masked indices fit array sizes
            let (m, p, st, reg) = unsafe {
                (
                    *methods.get_unchecked((rng.next() as usize) & 3),
                    *paths.get_unchecked((rng.next() as usize) % 6),
                    *statuses.get_unchecked((rng.next() as usize) & 3),
                    *regions.get_unchecked((rng.next() as usize) & 3),
                )
            };
            push_bytes(out, &mut pos, limit, m);
            push_bytes(out, &mut pos, limit, p);
            push_bytes(out, &mut pos, limit, st);
            push_bytes(out, &mut pos, limit, b"region=");
            push_bytes(out, &mut pos, limit, reg);
            push_bytes(out, &mut pos, limit, b" latency_us=");
            push_u32_dec(out, &mut pos, limit, 120 + (rng.next() % 450));
            push_bytes(out, &mut pos, limit, b" bytes=");
            push_u32_dec(out, &mut pos, limit, 512 + (rng.next() % 2048));
            push_bytes(out, &mut pos, limit, b"\n");
        } else if mode == 1 {
            let reg = unsafe { *regions.get_unchecked((seq as usize) & 3) };
            push_bytes(out, &mut pos, limit, b"{\"seq\":");
            push_u32_dec(out, &mut pos, limit, seq);
            push_bytes(out, &mut pos, limit, b",\"region\":\"");
            push_bytes(out, &mut pos, limit, reg);
            push_bytes(out, &mut pos, limit, b"\",\"cpu_pct\":");
            push_u32_dec(out, &mut pos, limit, 12 + (rng.next() % 75));
            push_bytes(out, &mut pos, limit, b",\"queue_depth\":");
            push_u32_dec(out, &mut pos, limit, rng.next() % 32);
            push_bytes(out, &mut pos, limit, b",\"status\":\"healthy\"}\n");
        } else {
            push_u32_dec(out, &mut pos, limit, seq);
            push_bytes(out, &mut pos, limit, b",node-0");
            push_u32_dec(out, &mut pos, limit, 1 + (rng.next() % 8));
            push_bytes(out, &mut pos, limit, b",lzp-order3,ratio=");
            push_u32_dec(out, &mut pos, limit, 210 + (rng.next() % 40));
            push_bytes(out, &mut pos, limit, b",throughput_mbps=");
            push_u32_dec(out, &mut pos, limit, 480 + (rng.next() % 90));
            push_bytes(out, &mut pos, limit, b",verified=true\n");
        }
        seq = seq.wrapping_add(1);
    }

    pos
}
