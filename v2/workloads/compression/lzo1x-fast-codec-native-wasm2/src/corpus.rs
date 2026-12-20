pub const MAX_INPUT_LEN: usize = 24576;

#[inline(always)]
fn splitmix32(s: u32) -> u32 {
    let mut z = s.wrapping_add(0x9E3779B9);
    z = (z ^ (z >> 16)).wrapping_mul(0x85EBCA6B);
    z = (z ^ (z >> 13)).wrapping_mul(0xC2B2AE35);
    z ^ (z >> 16)
}

pub fn generate_corpus(profile: u32, buf: &mut [u8]) -> usize {
    if profile == 0 {
        // 16KB telemetry + overlapping RLE + M1 (2049..3072) & M2 (1..2048) triggers
        let len = 12288;
        let mut rng = 0x12345678u32;
        let mut i = 0;
        while i < len {
            if i < 4096 {
                // High-entropy base window
                rng = splitmix32(rng);
                buf[i] = (rng & 0xFF) as u8;
            } else if i < 4400 {
                // Overlapping RLE run (dist = 1 and dist = 3)
                buf[i] = if i < 4250 { 0x5A } else { (i % 3) as u8 };
            } else if i < 6144 {
                // Short M2 matches at distance 256..1024
                buf[i] = buf[i - 512];
            } else if i < 6656 {
                // Step-1 region (frequent 4-byte matches every 16 bytes) so dict[] stays dense
                let local = i - 6144;
                if (local % 16) < 4 {
                    buf[i] = buf[4096 + (local % 4)];
                } else {
                    rng = splitmix32(rng);
                    buf[i] = ((rng >> 4) & 0xFF) as u8;
                }
            } else if i < 9216 {
                // 3-byte repeats at distance 2500 (with 4th byte flipped) after >= 8 literals -> triggers M1
                let local = i - 6656;
                if (local % 16) >= 8 && (local % 16) < 11 {
                    buf[i] = buf[i - 2500];
                } else if (local % 16) == 11 {
                    buf[i] = buf[i - 2500] ^ 0xFF;
                } else {
                    rng = splitmix32(rng);
                    buf[i] = ((rng >> 4) & 0xFF) as u8;
                }
            } else {
                // Structured ASCII records
                let tmpl = b"metric=cpu_util;node=edge-09;status=ok;\n";
                buf[i] = tmpl[(i - 9216) % tmpl.len()];
            }
            i += 1;
        }
        len
    } else if profile == 1 {
        // 24KB multi-range dictionary block: triggers M3 (<=16KB) and M4 (>16KB) matches
        let len = 24576;
        let mut rng = 0x9E3779B9u32;
        let mut i = 0;
        while i < len {
            if i < 4096 {
                rng = splitmix32(rng);
                buf[i] = (rng ^ (rng >> 8)) as u8;
            } else if i < 12288 {
                // M3 range (dist ~ 8192)
                buf[i] = if (i & 63) == 0 { 0xEE } else { buf[i - 4096] };
            } else if i < 18432 {
                rng = splitmix32(rng);
                buf[i] = (rng & 0x7F) as u8;
            } else {
                // M4 range (dist = 18000 > 16384!)
                buf[i] = if (i & 127) == 0 { 0xCC } else { buf[i - 18000] };
            }
            i += 1;
        }
        len
    } else {
        // 4KB high-entropy incompressible block (tests long literal runs > 255 bytes)
        let len = 4096;
        let mut rng = 0xCAFEBABEu32;
        let mut i = 0;
        while i < len {
            rng = splitmix32(rng);
            buf[i] = (rng ^ (rng >> 13)) as u8;
            i += 1;
        }
        len
    }
}
