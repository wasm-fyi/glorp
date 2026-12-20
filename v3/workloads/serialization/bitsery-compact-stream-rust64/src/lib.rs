#![no_std]
extern crate alloc;

mod arena;
mod bitstream;
mod telemetry;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh64::xxh64;

use crate::arena::reset_arena;
use crate::bitstream::{quantize_saturating_f32, BitseryError};
use crate::telemetry::{
    decode_snapshot, encode_snapshot, ActionState, EntityTelemetry, InventorySlot, WorldSnapshot,
    MAX_ENTITIES_PER_SNAPSHOT,
};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

fn norm_quat(a: f32, b: f32, c: f32, d: f32) -> [f32; 4] {
    let s = a * a + b * b + c * c + d * d;
    let inv = 1.0f32 / sqrt_approx(s);
    [a * inv, b * inv, c * inv, d * inv]
}

fn sqrt_approx(x: f32) -> f32 {
    let mut y = x;
    let mut i = y.to_bits();
    i = 0x5f37_59df - (i >> 1);
    y = f32::from_bits(i);
    y = y * (1.5 - 0.5 * x * y * y);
    y = y * (1.5 - 0.5 * x * y * y);
    x * y
}

fn synthesize_snapshot(seed: u64, tick: u32, num_entities: usize) -> WorldSnapshot {
    let mut rng = seed;
    let mut entities = Vec::with_capacity(num_entities);

    for i in 0..num_entities {
        let r1 = splitmix64(&mut rng);
        let r2 = splitmix64(&mut rng);
        let state = match i % 6 {
            0 => ActionState::Idle,
            1 => ActionState::Moving,
            2 => ActionState::Jumping,
            3 => ActionState::Crouching,
            4 => ActionState::Attacking,
            _ => ActionState::Stunned,
        };

        let inv_n = (r1 & 7) as usize + 1;
        let mut inventory = Vec::with_capacity(inv_n);
        for _k in 0..inv_n {
            let rk = splitmix64(&mut rng);
            inventory.push(InventorySlot {
                item_id: ((rk >> 4) & 0xFFF) as u16,
                stack: 1 + ((rk >> 16) % 99) as u8,
                durability: ((rk >> 24) % 101) as u8,
            });
        }

        let hist_n = ((r2 >> 8) & 7) as usize;
        let mut input_buttons = Vec::with_capacity(hist_n);
        for _ in 0..hist_n {
            input_buttons.push((splitmix64(&mut rng) & 0x3FF) as u16);
        }

        let q = norm_quat(
            ((r1 & 0xFF) as i32 - 128) as f32 * 0.01,
            (((r1 >> 8) & 0xFF) as i32 - 128) as f32 * 0.01,
            (((r1 >> 16) & 0xFF) as i32 - 128) as f32 * 0.01,
            1.0,
        );

        entities.push(EntityTelemetry {
            entity_id: 100 + i as u32 * 3,
            state,
            grounded: (r2 & 1) == 0,
            delta_pos: [
                (((r1 >> 24) & 0x7FF) as i32 - 1024) as i16,
                (((r2 >> 12) & 0x7FF) as i32 - 1024) as i16,
                (((r2 >> 24) & 0x7FF) as i32 - 1024) as i16,
            ],
            vel: [
                (((r1 >> 32) & 0x7F) as i32 - 64) as f32 * 0.75,
                (((r1 >> 40) & 0x7F) as i32 - 64) as f32 * 0.5,
                (((r2 >> 32) & 0x7F) as i32 - 64) as f32 * 0.25,
            ],
            orientation: q,
            health_pct: ((r2 >> 48) % 101) as f32,
            ammo_delta: ((r1 >> 56) as u8) as i8,
            inventory,
            input_buttons,
        });
    }

    WorldSnapshot {
        tick,
        anchor_chunk: [-1024 + ((tick & 0xFF) as i16 * 3), 64, 2048 - ((tick & 0xFF) as i16 * 5)],
        entities,
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_arena();

    let mut acc: u64 = 0xCBF2_9CE4_8422_2325;

    for idx in 0..4u32 {
        let count = 24 + (idx as usize) * 12;
        let snap = synthesize_snapshot(0xA1B2_C3D4_0000_0001 + idx as u64, 4200 + idx, count);
        let (encoded, total_bits) = match encode_snapshot(&snap) {
            Ok(v) => v,
            Err(_) => return 0xDEAD_0001,
        };
        let decoded = match decode_snapshot(&encoded) {
            Ok(v) => v,
            Err(_) => return 0xDEAD_0002,
        };

        if decoded.tick != snap.tick
            || decoded.anchor_chunk != snap.anchor_chunk
            || decoded.entities.len() != snap.entities.len()
        {
            return 0xDEAD_0003;
        }

        for (a, b) in snap.entities.iter().zip(decoded.entities.iter()) {
            if a.entity_id != b.entity_id
                || a.state != b.state
                || a.grounded != b.grounded
                || a.delta_pos != b.delta_pos
                || a.ammo_delta != b.ammo_delta
                || a.inventory.len() != b.inventory.len()
                || a.input_buttons != b.input_buttons
            {
                return 0xDEAD_0004;
            }
            for axis in 0..3 {
                let err = a.vel[axis] - b.vel[axis];
                if err < -0.15 || err > 0.15 {
                    return 0xDEAD_0005;
                }
            }
            let h_err = a.health_pct - b.health_pct;
            if h_err < -0.5 || h_err > 0.5 {
                return 0xDEAD_0006;
            }
            // Quaternion dot product (sign-invariant) must be near 1.0
            let dot = a.orientation[0] * b.orientation[0]
                + a.orientation[1] * b.orientation[1]
                + a.orientation[2] * b.orientation[2]
                + a.orientation[3] * b.orientation[3];
            let abs_dot = if dot < 0.0 { -dot } else { dot };
            if abs_dot < 0.995 {
                return 0xDEAD_0007;
            }
        }

        acc ^= xxh64(&encoded, total_bits as u64);
        acc = acc.rotate_left(9).wrapping_mul(1099511628211);

        // Truncated stream rejection check
        if encoded.len() > 16 {
            if decode_snapshot(&encoded[..encoded.len() - 8]).is_ok() {
                return 0xDEAD_0008;
            }
        }
    }

    // Saturating float-to-int edge case checks (NaN, +Inf, -Inf must not trap)
    let q_nan = quantize_saturating_f32(f32::NAN, -64.0, 64.0, 11);
    let q_inf = quantize_saturating_f32(f32::INFINITY, -64.0, 64.0, 11);
    let q_ninf = quantize_saturating_f32(f32::NEG_INFINITY, -64.0, 64.0, 11);
    acc ^= ((q_nan as u64) << 24) ^ ((q_inf as u64) << 12) ^ (q_ninf as u64);

    // Bounded container overflow test (7 bits for MAX_ENTITIES=64 -> inject count=99)
    let mut bad_buf = [0u8; 16];
    // tick=0 (24 bits), anchor=(0,0,0) (42 bits), total 66 bits; count=99 at bit 66
    let hdr_bits: u64 = 99u64 << 2;
    bad_buf[8] = (hdr_bits & 0xFF) as u8;
    bad_buf[9] = ((hdr_bits >> 8) & 0xFF) as u8;
    if !matches!(decode_snapshot(&bad_buf), Err(BitseryError::MaxSizeExceeded)) {
        return 0xDEAD_0009;
    }
    let _ = MAX_ENTITIES_PER_SNAPSHOT;
    acc
}
