use alloc::vec::Vec;
use glam::Vec2;
use libm::{cosf, sinf, sqrtf};
use xxhash_rust::xxh64::xxh64;

use crate::kdtree::{AgentKdTree, ObstacleKdTree};
use crate::orca::{compute_new_velocity, process_obstacles};
use crate::orca_types::{sqr, Agent, Obstacle};

pub struct Simulator {
    pub agents: Vec<Agent>,
    pub obstacles: Vec<Obstacle>,
    pub agent_tree: AgentKdTree,
    pub obst_tree: ObstacleKdTree,
    pub dt: f32,
}

impl Simulator {
    pub fn new(dt: f32) -> Self {
        Self {
            agents: Vec::new(),
            obstacles: Vec::new(),
            agent_tree: AgentKdTree::new(),
            obst_tree: ObstacleKdTree::new(),
            dt,
        }
    }

    pub fn add_agent(&mut self, pos: Vec2, goal: Vec2, radius: f32, max_speed: f32) -> usize {
        let id = self.agents.len();
        self.agents
            .push(Agent::new(id, pos, goal, radius, max_speed));
        id
    }

    pub fn add_obstacle_polygon(&mut self, verts: &[Vec2]) {
        if verts.len() < 2 {
            return;
        }
        let base = self.obstacles.len();
        let n = verts.len();
        for (i, &pt) in verts.iter().enumerate() {
            let next = base + ((i + 1) % n);
            let prev = base + ((i + n - 1) % n);
            self.obstacles.push(Obstacle {
                point: pt,
                unit_dir: Vec2::ZERO,
                next,
                prev,
                is_convex: true,
                id: base + i,
            });
        }
    }

    pub fn build_obstacles(&mut self) {
        process_obstacles(&mut self.obstacles);
        self.obst_tree.build(&mut self.obstacles);
    }

    pub fn update_pref_velocities(&mut self) {
        for a in &mut self.agents {
            let to_goal = a.goal - a.pos;
            let dist_sq = to_goal.length_squared();
            if dist_sq <= 1e-4 {
                a.pref_vel = Vec2::ZERO;
            } else if dist_sq < sqr(a.max_speed * self.dt) {
                a.pref_vel = to_goal / self.dt;
            } else {
                a.pref_vel = to_goal / sqrtf(dist_sq) * a.max_speed;
            }
        }
    }

    pub fn step(&mut self) -> f32 {
        self.agent_tree.build(&self.agents);

        // Snapshot agents for neighbor queries + ORCA line construction.
        let snapshot = self.agents.clone();
        for a in &mut self.agents {
            a.agent_neighbors.clear();
            a.obst_neighbors.clear();

            let mut range_sq = sqr(a.neighbor_dist);
            self.agent_tree
                .query_neighbors(a, &snapshot, &mut range_sq);

            let obst_range_sq = sqr(a.time_horizon_obst * a.max_speed + a.radius);
            self.obst_tree
                .query_neighbors(a, &self.obstacles, obst_range_sq);

            compute_new_velocity(a, &snapshot, &self.obstacles, self.dt);
        }

        let mut min_clearance = f32::INFINITY;
        for a in &mut self.agents {
            a.vel = a.new_vel;
            a.pos += a.vel * self.dt;
        }

        // Measure minimum pairwise clearance across agents.
        let n = self.agents.len();
        for i in 0..n {
            for j in (i + 1)..n {
                let d = (self.agents[i].pos - self.agents[j].pos).length()
                    - (self.agents[i].radius + self.agents[j].radius);
                if d < min_clearance {
                    min_clearance = d;
                }
            }
        }
        min_clearance
    }

    pub fn hash_state(&self, mut h: u64) -> u64 {
        let mut buf = [0u8; 16];
        for a in &self.agents {
            let qx = (a.pos.x * 1024.0) as i32;
            let qy = (a.pos.y * 1024.0) as i32;
            let vx = (a.vel.x * 1024.0) as i32;
            let vy = (a.vel.y * 1024.0) as i32;
            buf[0..4].copy_from_slice(&qx.to_le_bytes());
            buf[4..8].copy_from_slice(&qy.to_le_bytes());
            buf[8..12].copy_from_slice(&vx.to_le_bytes());
            buf[12..16].copy_from_slice(&vy.to_le_bytes());
            h ^= xxh64(&buf, 0x9e3779b97f4a7c15);
            h = h.wrapping_mul(1099511628211);
        }
        h
    }
}

pub fn run_kats() -> Option<u64> {
    // 1. Head-on 2-agent reciprocal avoidance: agents must pass smoothly without colliding.
    let mut sim = Simulator::new(0.25);
    sim.add_agent(Vec2::new(-12.0, 0.0), Vec2::new(12.0, 0.0), 1.5, 2.0);
    sim.add_agent(Vec2::new(12.0, 0.05), Vec2::new(-12.0, -0.05), 1.5, 2.0);
    sim.build_obstacles();

    let mut min_clear = f32::INFINITY;
    for _ in 0..80 {
        sim.update_pref_velocities();
        let c = sim.step();
        if c < min_clear {
            min_clear = c;
        }
    }
    if min_clear < -0.05 {
        return None;
    }
    if (sim.agents[0].pos - sim.agents[0].goal).length() > 1.0 {
        return None;
    }
    if (sim.agents[1].pos - sim.agents[1].goal).length() > 1.0 {
        return None;
    }
    let mut h = sim.hash_state(14695981039346656037);

    // 2. Agent vs central box obstacle: agent navigates around obstacle without penetrating it.
    let mut obs_sim = Simulator::new(0.25);
    obs_sim.add_obstacle_polygon(&[
        Vec2::new(-3.0, -3.0),
        Vec2::new(3.0, -3.0),
        Vec2::new(3.0, 3.0),
        Vec2::new(-3.0, 3.0),
    ]);
    obs_sim.build_obstacles();
    obs_sim.add_agent(Vec2::new(-12.0, 0.4), Vec2::new(12.0, 0.0), 1.2, 2.0);
    for _ in 0..80 {
        obs_sim.update_pref_velocities();
        obs_sim.step();
        let p = obs_sim.agents[0].pos;
        if p.x.abs() < 2.8 && p.y.abs() < 2.8 {
            return None;
        }
    }
    h = obs_sim.hash_state(h);
    Some(h)
}

pub fn run_circle_antipodal_scenario(mut h: u64) -> u64 {
    let mut sim = Simulator::new(0.25);
    let n = 64usize;
    let radius_ring = 42.0f32;
    let tau = core::f32::consts::TAU;

    for i in 0..n {
        let angle = tau * (i as f32) / (n as f32);
        let pos = Vec2::new(cosf(angle), sinf(angle)) * radius_ring;
        let goal = -pos;
        let r = 1.2 + ((i % 4) as f32) * 0.2;
        let spd = 2.0 + ((i % 3) as f32) * 0.15;
        let id = sim.add_agent(pos, goal, r, spd);
        sim.agents[id].neighbor_dist = 18.0;
        sim.agents[id].max_neighbors = 12;
    }
    sim.build_obstacles();

    let mut min_clear = f32::INFINITY;
    for step in 0..160 {
        sim.update_pref_velocities();
        let c = sim.step();
        if c < min_clear {
            min_clear = c;
        }
        if step % 20 == 19 {
            h = sim.hash_state(h);
        }
    }
    let cq = (min_clear * 1000.0) as i32 as u64;
    h ^= cq;
    h.wrapping_mul(1099511628211)
}

pub fn run_corridor_pillars_scenario(mut h: u64) -> u64 {
    let mut sim = Simulator::new(0.25);

    // Top & bottom corridor walls + two staggered central pillars
    sim.add_obstacle_polygon(&[
        Vec2::new(-50.0, 14.0),
        Vec2::new(50.0, 14.0),
        Vec2::new(50.0, 20.0),
        Vec2::new(-50.0, 20.0),
    ]);
    sim.add_obstacle_polygon(&[
        Vec2::new(-50.0, -20.0),
        Vec2::new(50.0, -20.0),
        Vec2::new(50.0, -14.0),
        Vec2::new(-50.0, -14.0),
    ]);
    sim.add_obstacle_polygon(&[
        Vec2::new(-8.0, 2.0),
        Vec2::new(-2.0, 2.0),
        Vec2::new(-2.0, 8.0),
        Vec2::new(-8.0, 8.0),
    ]);
    sim.add_obstacle_polygon(&[
        Vec2::new(2.0, -8.0),
        Vec2::new(8.0, -8.0),
        Vec2::new(8.0, -2.0),
        Vec2::new(2.0, -2.0),
    ]);
    sim.build_obstacles();

    // 24 agents moving left->right, 24 moving right->left
    for row in 0..4 {
        for col in 0..6 {
            let y = -9.0 + (row as f32) * 6.0;
            let x = -40.0 + (col as f32) * 3.5;
            sim.add_agent(Vec2::new(x, y), Vec2::new(-x + 6.0, y), 1.1, 2.1);
            sim.add_agent(Vec2::new(-x, y + 0.5), Vec2::new(x - 6.0, y + 0.5), 1.1, 2.1);
        }
    }

    for step in 0..140 {
        sim.update_pref_velocities();
        sim.step();
        if step % 20 == 19 {
            h = sim.hash_state(h);
        }
    }
    h
}

pub fn run_plaza_intersection_scenario(mut h: u64) -> u64 {
    let mut sim = Simulator::new(0.25);

    // 4 corner block obstacles forming a 4-way plaza
    let corners = [
        (-30.0, -30.0, -12.0, -12.0),
        (12.0, -30.0, 30.0, -12.0),
        (12.0, 12.0, 30.0, 30.0),
        (-30.0, 12.0, -12.0, 30.0),
    ];
    for (x0, y0, x1, y1) in corners {
        sim.add_obstacle_polygon(&[
            Vec2::new(x0, y0),
            Vec2::new(x1, y0),
            Vec2::new(x1, y1),
            Vec2::new(x0, y1),
        ]);
    }
    sim.build_obstacles();

    // 4 streams of 16 agents each entering from N, S, E, W
    for lane in 0..4 {
        for rank in 0..4 {
            let offset = -6.0 + (lane as f32) * 4.0;
            let dist = 16.0 + (rank as f32) * 3.8;
            sim.add_agent(Vec2::new(-dist, offset), Vec2::new(dist, offset), 1.0, 2.2);
            sim.add_agent(Vec2::new(dist, -offset), Vec2::new(-dist, -offset), 1.0, 2.2);
            sim.add_agent(Vec2::new(offset, -dist), Vec2::new(offset, dist), 1.0, 2.2);
            sim.add_agent(Vec2::new(-offset, dist), Vec2::new(-offset, -dist), 1.0, 2.2);
        }
    }

    for step in 0..120 {
        sim.update_pref_velocities();
        sim.step();
        if step % 20 == 19 {
            h = sim.hash_state(h);
        }
    }
    h
}
