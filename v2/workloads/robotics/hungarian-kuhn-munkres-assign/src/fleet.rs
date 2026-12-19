use glam::Vec2;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

#[derive(Clone, Copy)]
pub struct RobotAgent {
    pub pos: Vec2,
    pub battery: f32,
    pub speed: f32,
    pub capability: u8,
}

#[derive(Clone, Copy)]
pub struct PickupTask {
    pub pickup: Vec2,
    pub dropoff: Vec2,
    pub priority: f32,
    pub required_cap: u8,
}

fn rand_range(rng: &mut ChaCha8Rng, lo: f32, hi: f32) -> f32 {
    let u = (rng.next_u32() as f32) / (u32::MAX as f32);
    lo + (hi - lo) * u
}

pub fn generate_fleet_wave(wave: u64, n: usize) -> (Vec<RobotAgent>, Vec<PickupTask>) {
    let mut rng = ChaCha8Rng::seed_from_u64(0x4B55484E_4D554E4B ^ wave.wrapping_mul(0x9E3779B97F4A7C15));
    let mut robots = Vec::with_capacity(n);
    let mut tasks = Vec::with_capacity(n);

    for i in 0..n {
        let pos = Vec2::new(rand_range(&mut rng, 0.0, 120.0), rand_range(&mut rng, 0.0, 80.0));
        let battery = rand_range(&mut rng, 0.20, 1.0);
        let speed = rand_range(&mut rng, 1.2, 2.2);
        let capability = (i % 3) as u8;
        robots.push(RobotAgent {
            pos,
            battery,
            speed,
            capability,
        });
    }

    for i in 0..n {
        let pickup = Vec2::new(rand_range(&mut rng, 0.0, 120.0), rand_range(&mut rng, 0.0, 80.0));
        let dropoff = Vec2::new(rand_range(&mut rng, 0.0, 120.0), rand_range(&mut rng, 0.0, 80.0));
        let priority = rand_range(&mut rng, 0.5, 2.5);
        let required_cap = ((i + (rng.next_u32() as usize & 1)) % 3) as u8;
        tasks.push(PickupTask {
            pickup,
            dropoff,
            priority,
            required_cap,
        });
    }

    (robots, tasks)
}

/// Builds N x N integer cost matrix (millisecond travel/energy cost) for Kuhn-Munkres.
pub fn build_cost_matrix(robots: &[RobotAgent], tasks: &[PickupTask], cost: &mut [i64]) {
    let n = robots.len();
    for i in 0..n {
        let r = robots[i];
        let row = &mut cost[i * n..(i + 1) * n];
        for j in 0..n {
            let t = tasks[j];
            // Warehouse aisle Manhattan-blended distance + task travel
            let d_vec = (r.pos - t.pickup).abs();
            let manhattan = d_vec.x + d_vec.y;
            let euclid = r.pos.distance(t.pickup);
            let travel_time = (0.65 * manhattan + 0.35 * euclid) / r.speed;

            let job_len = t.pickup.distance(t.dropoff);
            let energy_need = (manhattan + job_len) * 0.0028;
            let battery_penalty = if r.battery < energy_need + 0.15 {
                450.0 * (energy_need + 0.15 - r.battery)
            } else {
                0.0
            };
            let cap_penalty = if r.capability < t.required_cap { 85.0 } else { 0.0 };
            let total = (travel_time * t.priority + battery_penalty + cap_penalty) * 100.0;
            row[j] = libm::roundf(total) as i64;
        }
    }
}
