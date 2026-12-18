#![no_std]

mod corpus;
mod decoder;
mod encoder;
mod matchfinder;
mod models;
mod range;
mod state;

use core::panic::PanicInfo;
use corpus::{crc32, fnv1a_update, generate_binary_frames, generate_mixed_corpus, generate_telemetry_json};
use decoder::decode_lzma;
use encoder::encode_lzma;
use matchfinder::HashChainMatchFinder;
use models::LzmaModels;
use state::{LzmaProps, MAX_COMP, MAX_INPUT};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

struct Workspace {
    models: LzmaModels,
    mf: HashChainMatchFinder,
    input: [u8; MAX_INPUT],
    compressed: [u8; MAX_COMP],
    decoded: [u8; MAX_INPUT],
}

impl Workspace {
    const fn new() -> Self {
        Self {
            models: LzmaModels::new(),
            mf: HashChainMatchFinder::new(),
            input: [0u8; MAX_INPUT],
            compressed: [0u8; MAX_COMP],
            decoded: [0u8; MAX_INPUT],
        }
    }
}

static mut WORKSPACE: Workspace = Workspace::new();

#[inline]
fn mix64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h = h.wrapping_mul(0x100_0000_01B3);
    h ^= h >> 33;
    h = h.wrapping_mul(0xFF51_AFD7_ED55_8CCD);
    h ^= h >> 33;
    h
}

fn run_roundtrip(ws: &mut Workspace, input_len: usize, props: LzmaProps, expect_compress: bool) -> Result<(usize, u32, u64), u64> {
    let comp_len = match encode_lzma(
        &mut ws.models,
        &mut ws.mf,
        props,
        &ws.input[..input_len],
        &mut ws.compressed,
    ) {
        Some(n) => n,
        None => return Err(0xDEAD_0001),
    };

    if expect_compress && comp_len >= input_len {
        return Err(0xDEAD_0002 | ((comp_len as u64) << 32));
    }

    // Clear decoded region before decoding to ensure fresh write
    let mut i = 0usize;
    while i < input_len {
        ws.decoded[i] = 0;
        i += 1;
    }

    let dec_len = match decode_lzma(
        &mut ws.models,
        &ws.compressed[..comp_len],
        &mut ws.decoded[..input_len],
    ) {
        Some(n) => n,
        None => return Err(0xDEAD_0003),
    };

    if dec_len != input_len {
        return Err(0xDEAD_0004 | ((dec_len as u64) << 32));
    }

    // Byte-for-byte round-trip verification
    let mut j = 0usize;
    while j < input_len {
        if ws.decoded[j] != ws.input[j] {
            return Err(0xDEAD_0005 | ((j as u64) << 32));
        }
        j += 1;
    }

    let comp_crc = crc32(&ws.compressed[..comp_len]);
    let dec_fnv = fnv1a_update(0xCBF2_9CE4_8422_2325, &ws.decoded[..dec_len]);
    Ok((comp_len, comp_crc, dec_fnv))
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // SAFETY: Single-threaded Wasm core execution; all models/tables are reset per stream.
    let ws = unsafe { &mut *core::ptr::addr_of_mut!(WORKSPACE) };

    let mut digest: u64 = 0xCBF2_9CE4_8422_2325;

    // Trial 1: Structured JSON telemetry logs with standard LZMA defaults (lc=3, lp=0, pb=2)
    let len0 = generate_telemetry_json(&mut ws.input, 16384);
    match run_roundtrip(ws, len0, LzmaProps::new(3, 0, 2), true) {
        Ok((comp_len, comp_crc, dec_fnv)) => {
            digest = mix64(digest, len0 as u64);
            digest = mix64(digest, comp_len as u64);
            digest = mix64(digest, comp_crc as u64);
            digest = mix64(digest, dec_fnv);
        }
        Err(code) => return code,
    }

    // Trial 2: 16-byte aligned binary telemetry frames with (lc=2, lp=2, pb=2)
    let len1 = generate_binary_frames(&mut ws.input, 16384);
    match run_roundtrip(ws, len1, LzmaProps::new(2, 2, 2), true) {
        Ok((comp_len, comp_crc, dec_fnv)) => {
            digest = mix64(digest, len1 as u64);
            digest = mix64(digest, comp_len as u64);
            digest = mix64(digest, comp_crc as u64);
            digest = mix64(digest, dec_fnv);
        }
        Err(code) => return code | 0x0010_0000,
    }

    // Trial 3: Mixed code text, overlapping periodic runs, and high-entropy bursts with (lc=3, lp=1, pb=2)
    let len2 = generate_mixed_corpus(&mut ws.input, 20480);
    match run_roundtrip(ws, len2, LzmaProps::new(3, 1, 2), true) {
        Ok((comp_len, comp_crc, dec_fnv)) => {
            digest = mix64(digest, len2 as u64);
            digest = mix64(digest, comp_len as u64);
            digest = mix64(digest, comp_crc as u64);
            digest = mix64(digest, dec_fnv);
        }
        Err(code) => return code | 0x0020_0000,
    }

    // Trial 4: Negative integrity check — flip a bit in the compressed payload and confirm decoder rejects or mismatches
    if let Some(comp_len) = encode_lzma(
        &mut ws.models,
        &mut ws.mf,
        LzmaProps::new(3, 0, 2),
        &ws.input[..2048],
        &mut ws.compressed,
    ) {
        let mid = comp_len / 2;
        ws.compressed[mid] ^= 0x40;
        let corrupted_detected = match decode_lzma(
            &mut ws.models,
            &ws.compressed[..comp_len],
            &mut ws.decoded[..2048],
        ) {
            None => 1u64,
            Some(n) => {
                let mut diff = n != 2048;
                let mut k = 0usize;
                while k < 2048 && !diff {
                    if ws.decoded[k] != ws.input[k] {
                        diff = true;
                    }
                    k += 1;
                }
                if diff { 2u64 } else { return 0xDEAD_0099; }
            }
        };
        digest = mix64(digest, corrupted_detected);
        digest = mix64(digest, comp_len as u64);
    } else {
        return 0xDEAD_0098;
    }

    digest
}
