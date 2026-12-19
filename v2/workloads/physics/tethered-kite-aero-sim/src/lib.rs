mod aero;
mod parafoil;
mod tether;
mod wind;

use glam::Vec3;
use parafoil::Parafoil;
use tether::{TetherSystem, NUM_TETHER_NODES};
use wind::WindField;
use xxhash_rust::xxh3::xxh3_64;

fn run_flight_sim(num_frames: usize) -> Option<(u64, Parafoil, TetherSystem)> {
    let wind = WindField::new();
    let init_pos = Vec3::new(62.0, -8.0, 52.0);
    let mut kite = Parafoil::new(init_pos);
    let confluence = init_pos - Vec3::new(0.0, 0.0, 5.2);
    let mut tether = TetherSystem::new(78.0, confluence);

    let frame_dt = 1.0f32 / 60.0;
    let substeps = 4usize;
    let sub_dt = frame_dt / (substeps as f32);

    for f in 0..num_frames {
        let t_frame = (f as f32) * frame_dt;
        kite.update_controller(t_frame, tether.total_length);

        let cycle_t = t_frame % 18.0;
        let reel_speed = if cycle_t >= 12.5 && tether.total_length > 65.0 {
            -2.4
        } else if tether.last_tension > 900.0 && tether.total_length < 180.0 {
            1.6
        } else {
            0.0
        };

        for s in 0..substeps {
            let t = t_frame + (s as f32) * sub_dt;
            kite.step(&wind, &mut tether, t, sub_dt, reel_speed);
        }

        if kite.pos.z <= 5.5 || !kite.pos.is_finite() {
            return None;
        }
    }

    // Serialize state for XXH3-64 digest
    let mut buf = [0u8; 640];
    let mut off = 0usize;
    let push_u32 = |buf: &mut [u8], off: &mut usize, v: u32| {
        buf[*off..*off + 4].copy_from_slice(&v.to_le_bytes());
        *off += 4;
    };
    let push_v3 = |buf: &mut [u8], off: &mut usize, v: Vec3| {
        push_u32(buf, off, v.x.to_bits());
        push_u32(buf, off, v.y.to_bits());
        push_u32(buf, off, v.z.to_bits());
    };

    push_v3(&mut buf, &mut off, kite.pos);
    push_v3(&mut buf, &mut off, kite.vel);
    push_v3(&mut buf, &mut off, kite.omega);
    push_u32(&mut buf, &mut off, kite.rot.x.to_bits());
    push_u32(&mut buf, &mut off, kite.rot.y.to_bits());
    push_u32(&mut buf, &mut off, kite.rot.z.to_bits());
    push_u32(&mut buf, &mut off, kite.rot.w.to_bits());
    push_u32(&mut buf, &mut off, tether.total_length.to_bits());
    push_u32(&mut buf, &mut off, tether.last_tension.to_bits());
    let e_bits = (tether.harvested_energy_j as f32).to_bits();
    push_u32(&mut buf, &mut off, e_bits);

    for i in 0..NUM_TETHER_NODES {
        push_v3(&mut buf, &mut off, tether.pos[i]);
    }

    let hash = xxh3_64(&buf[..off]);
    Some((hash, kite, tether))
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let Some((hash, kite, tether)) = run_flight_sim(420) else {
        return 0xDEAD0001;
    };
    if tether.last_tension <= 50.0 || kite.pos.z < 15.0 {
        return 0xDEAD0002;
    }
    hash
}
