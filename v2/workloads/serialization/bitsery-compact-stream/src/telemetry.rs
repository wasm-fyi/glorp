use alloc::vec::Vec;
use crate::bitstream::{BitReader, BitWriter, BitseryError};

pub const MAX_INVENTORY_ITEMS: usize = 16;
pub const MAX_ENTITIES_PER_SNAPSHOT: usize = 64;
pub const MAX_INPUT_HISTORY: usize = 8;

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum ActionState {
    Idle = 0,
    Moving = 1,
    Jumping = 2,
    Crouching = 3,
    Attacking = 4,
    Stunned = 5,
}

#[derive(Clone, Copy)]
pub struct InventorySlot {
    pub item_id: u16,   // 12 bits (0..4095)
    pub stack: u8,      // bounded 1..99 (7 bits)
    pub durability: u8, // 0..100 (7 bits)
}

#[derive(Clone)]
pub struct EntityTelemetry {
    pub entity_id: u32,            // 20 bits
    pub state: ActionState,        // 3 bits (0..5)
    pub grounded: bool,            // 1 bit
    pub delta_pos: [i16; 3],       // delta-packed signed 11 bits each (-1024..1023)
    pub vel: [f32; 3],             // quantized [-64.0, 64.0] @ 11 bits each
    pub orientation: [f32; 4],     // smallest-three compressed quaternion (2 + 3*10 = 32 bits)
    pub health_pct: f32,           // quantized [0.0, 100.0] @ 8 bits
    pub ammo_delta: i8,            // signed 8-bit delta via sign-extension
    pub inventory: Vec<InventorySlot>,
    pub input_buttons: Vec<u16>,   // bounded history (max 8 entries, 10 bits each)
}

pub struct WorldSnapshot {
    pub tick: u32,
    pub anchor_chunk: [i16; 3],
    pub entities: Vec<EntityTelemetry>,
}

const QUAT_INV_SQRT2: f32 = 0.70710678;

fn write_compressed_quat(w: &mut BitWriter, q: [f32; 4]) {
    let mut best_idx = 0usize;
    let mut best_abs = -1.0f32;
    for i in 0..4 {
        let a = if q[i] < 0.0 { -q[i] } else { q[i] };
        if a > best_abs {
            best_abs = a;
            best_idx = i;
        }
    }
    let sign = if q[best_idx] < 0.0 { -1.0f32 } else { 1.0f32 };
    w.write_bits(best_idx as u64, 2);
    for i in 0..4 {
        if i != best_idx {
            w.write_float_quantized(q[i] * sign, -QUAT_INV_SQRT2, QUAT_INV_SQRT2, 10);
        }
    }
}

fn read_compressed_quat(r: &mut BitReader) -> Result<[f32; 4], BitseryError> {
    let largest_idx = r.read_bits(2)? as usize;
    let mut q = [0.0f32; 4];
    let mut sum_sq = 0.0f32;
    for i in 0..4 {
        if i != largest_idx {
            let v = r.read_float_quantized(-QUAT_INV_SQRT2, QUAT_INV_SQRT2, 10)?;
            q[i] = v;
            sum_sq += v * v;
        }
    }
    let rem = if 1.0 - sum_sq > 0.0 { 1.0 - sum_sq } else { 0.0 };
    q[largest_idx] = sqrt_f32(rem);
    Ok(q)
}

#[inline]
fn sqrt_f32(x: f32) -> f32 {
    if x <= 0.0 {
        return 0.0;
    }
    // Wasm f32.sqrt single instruction via core::arch or Newton-Raphson fallback
    let mut y = x;
    let mut i = y.to_bits();
    i = 0x5f37_59df - (i >> 1);
    y = f32::from_bits(i);
    y = y * (1.5 - 0.5 * x * y * y);
    y = y * (1.5 - 0.5 * x * y * y);
    x * y
}

pub fn encode_snapshot(snap: &WorldSnapshot) -> Result<(Vec<u8>, usize), BitseryError> {
    let mut w = BitWriter::with_capacity(4096);
    w.write_bits(snap.tick as u64, 24);
    for axis in snap.anchor_chunk {
        w.write_signed_bits(axis as i32, 14);
    }
    w.write_bounded_len(snap.entities.len(), MAX_ENTITIES_PER_SNAPSHOT)?;

    for ent in &snap.entities {
        w.write_bits(ent.entity_id as u64, 20);
        w.write_value_range(ent.state as i32, 0, 5)?;
        w.write_bool(ent.grounded);
        for d in ent.delta_pos {
            w.write_value_range(d as i32, -1024, 1023)?;
        }
        for v in ent.vel {
            w.write_float_quantized(v, -64.0, 64.0, 11);
        }
        write_compressed_quat(&mut w, ent.orientation);
        w.write_float_quantized(ent.health_pct, 0.0, 100.0, 8);
        w.write_signed_bits(ent.ammo_delta as i32, 8);

        w.write_bounded_len(ent.inventory.len(), MAX_INVENTORY_ITEMS)?;
        for slot in &ent.inventory {
            w.write_bits(slot.item_id as u64, 12);
            w.write_value_range(slot.stack as i32, 1, 99)?;
            w.write_value_range(slot.durability as i32, 0, 100)?;
        }

        w.write_bounded_len(ent.input_buttons.len(), MAX_INPUT_HISTORY)?;
        for &btn in &ent.input_buttons {
            w.write_bits(btn as u64, 10);
        }
    }

    Ok(w.finish())
}

pub fn decode_snapshot(bytes: &[u8]) -> Result<WorldSnapshot, BitseryError> {
    let mut r = BitReader::new(bytes);
    let tick = r.read_bits(24)? as u32;
    let anchor_chunk = [
        r.read_signed_bits(14)? as i16,
        r.read_signed_bits(14)? as i16,
        r.read_signed_bits(14)? as i16,
    ];
    let ent_count = r.read_bounded_len(MAX_ENTITIES_PER_SNAPSHOT)?;
    let mut entities = Vec::with_capacity(ent_count);

    for _ in 0..ent_count {
        let entity_id = r.read_bits(20)? as u32;
        let state_raw = r.read_value_range(0, 5)? as u8;
        let state = match state_raw {
            0 => ActionState::Idle,
            1 => ActionState::Moving,
            2 => ActionState::Jumping,
            3 => ActionState::Crouching,
            4 => ActionState::Attacking,
            5 => ActionState::Stunned,
            _ => return Err(BitseryError::InvalidData),
        };
        let grounded = r.read_bool()?;
        let delta_pos = [
            r.read_value_range(-1024, 1023)? as i16,
            r.read_value_range(-1024, 1023)? as i16,
            r.read_value_range(-1024, 1023)? as i16,
        ];
        let vel = [
            r.read_float_quantized(-64.0, 64.0, 11)?,
            r.read_float_quantized(-64.0, 64.0, 11)?,
            r.read_float_quantized(-64.0, 64.0, 11)?,
        ];
        let orientation = read_compressed_quat(&mut r)?;
        let health_pct = r.read_float_quantized(0.0, 100.0, 8)?;
        let ammo_delta = r.read_signed_bits(8)? as i8;

        let inv_len = r.read_bounded_len(MAX_INVENTORY_ITEMS)?;
        let mut inventory = Vec::with_capacity(inv_len);
        for _ in 0..inv_len {
            let item_id = r.read_bits(12)? as u16;
            let stack = r.read_value_range(1, 99)? as u8;
            let durability = r.read_value_range(0, 100)? as u8;
            inventory.push(InventorySlot { item_id, stack, durability });
        }

        let hist_len = r.read_bounded_len(MAX_INPUT_HISTORY)?;
        let mut input_buttons = Vec::with_capacity(hist_len);
        for _ in 0..hist_len {
            input_buttons.push(r.read_bits(10)? as u16);
        }

        entities.push(EntityTelemetry {
            entity_id,
            state,
            grounded,
            delta_pos,
            vel,
            orientation,
            health_pct,
            ammo_delta,
            inventory,
            input_buttons,
        });
    }

    Ok(WorldSnapshot {
        tick,
        anchor_chunk,
        entities,
    })
}
