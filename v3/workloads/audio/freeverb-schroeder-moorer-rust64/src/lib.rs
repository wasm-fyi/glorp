#![no_std]

mod allpass;
mod comb;
mod reverb;

use core::cell::UnsafeCell;
use core::f32::consts::TAU;
use core::panic::PanicInfo;
use reverb::Freeverb;
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

const SAMPLE_RATE: f32 = 44100.0;
const BLOCK_LEN: usize = 512;
const NUM_BLOCKS: usize = 16; // 8,192 frames (~186 ms per preset)

struct AudioWorkspace {
    reverb: Freeverb,
    in_l: [f32; BLOCK_LEN],
    in_r: [f32; BLOCK_LEN],
    out_l: [f32; BLOCK_LEN],
    out_r: [f32; BLOCK_LEN],
    pcm_bytes: [u8; BLOCK_LEN * 4],
}

static WORKSPACE: StateCell<AudioWorkspace> = StateCell(UnsafeCell::new(AudioWorkspace {
    reverb: Freeverb::new(),
    in_l: [0.0; BLOCK_LEN],
    in_r: [0.0; BLOCK_LEN],
    out_l: [0.0; BLOCK_LEN],
    out_r: [0.0; BLOCK_LEN],
    pcm_bytes: [0; BLOCK_LEN * 4],
}));

#[inline(always)]
fn quantize_i16(x: f32) -> i16 {
    let clamped = if x > 1.0 {
        1.0
    } else if x < -1.0 {
        -1.0
    } else {
        x
    };
    let scaled = clamped * 32767.0;
    let rounded = if scaled >= 0.0 {
        scaled + 0.5
    } else {
        scaled - 0.5
    };
    rounded as i16
}

fn fill_excitation_block(ws: &mut AudioWorkspace, block_idx: usize) {
    let base = block_idx * BLOCK_LEN;
    let mut i = 0;
    while i < BLOCK_LEN {
        let idx = base + i;
        // Two percussive guitar/pluck chords at sample 0 and sample 2048, followed by silence tail
        let (l, r) = if idx < 2048 {
            let t = (idx as f32) / SAMPLE_RATE;
            let env = libm::expf(-t * 18.0);
            let s_l = env
                * (0.45 * libm::sinf(TAU * 220.0 * t)
                    + 0.30 * libm::sinf(TAU * 329.63 * t + 0.4)
                    + 0.25 * libm::sinf(TAU * 554.37 * t));
            let s_r = env
                * (0.40 * libm::sinf(TAU * 220.0 * t + 0.8)
                    + 0.35 * libm::cosf(TAU * 440.0 * t)
                    + 0.25 * libm::sinf(TAU * 659.25 * t));
            (s_l, s_r)
        } else if idx >= 2048 && idx < 4096 {
            let t = ((idx - 2048) as f32) / SAMPLE_RATE;
            let env = libm::expf(-t * 14.0);
            let s_l = env
                * (0.50 * libm::sinf(TAU * 293.66 * t)
                    + 0.30 * libm::sinf(TAU * 440.0 * t + 0.2));
            let s_r = env
                * (0.45 * libm::cosf(TAU * 293.66 * t)
                    + 0.35 * libm::sinf(TAU * 587.33 * t + 0.6));
            (s_l, s_r)
        } else {
            (0.0, 0.0)
        };
        ws.in_l[i] = l;
        ws.in_r[i] = r;
        i += 1;
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *WORKSPACE.0.get() };

    struct Preset {
        room: f32,
        damp: f32,
        wet: f32,
        dry: f32,
        width: f32,
        freeze: bool,
    }

    let presets = [
        Preset { room: 0.45, damp: 0.65, wet: 0.35, dry: 0.55, width: 0.85, freeze: false },
        Preset { room: 0.88, damp: 0.25, wet: 0.65, dry: 0.35, width: 1.00, freeze: false },
        Preset { room: 0.92, damp: 0.15, wet: 0.80, dry: 0.20, width: 0.60, freeze: true },
    ];

    let mut hasher = Xxh64::new(0x5245_5645_5242_3634);

    for (p_idx, preset) in presets.iter().enumerate() {
        ws.reverb.init_defaults();
        ws.reverb.set_room_size(preset.room);
        ws.reverb.set_damp(preset.damp);
        ws.reverb.set_wet(preset.wet);
        ws.reverb.set_dry(preset.dry);
        ws.reverb.set_width(preset.width);
        ws.reverb.set_freeze(preset.freeze);

        let mut tail_energy = 0.0f32;
        let mut stereo_diff = 0.0f32;

        let mut blk = 0;
        while blk < NUM_BLOCKS {
            fill_excitation_block(ws, blk);
            ws.reverb
                .process_block(&ws.in_l, &ws.in_r, &mut ws.out_l, &mut ws.out_r);

            let mut i = 0;
            while i < BLOCK_LEN {
                let l = ws.out_l[i];
                let r = ws.out_r[i];
                if blk >= NUM_BLOCKS - 4 {
                    tail_energy += l * l + r * r;
                    stereo_diff += libm::fabsf(l - r);
                }
                let ql = quantize_i16(l).to_le_bytes();
                let qr = quantize_i16(r).to_le_bytes();
                let base = i * 4;
                ws.pcm_bytes[base] = ql[0];
                ws.pcm_bytes[base + 1] = ql[1];
                ws.pcm_bytes[base + 2] = qr[0];
                ws.pcm_bytes[base + 3] = qr[1];
                i += 1;
            }
            hasher.update(&ws.pcm_bytes);
            blk += 1;
        }

        // Non-frozen presets must produce a real decaying stereo tail (>0 energy, L != R)
        if !preset.freeze && (tail_energy < 1e-4 || stereo_diff < 1e-3) {
            return 0xDEAD_0004_0000_0000 | (p_idx as u64);
        }
    }

    hasher.digest()
}
