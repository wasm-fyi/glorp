use crate::bodies::{simd_aabb_overlap, Body, Pair};
use crate::hgrid::HierarchicalGrid;

/// Cross-validates HGrid broadphase against exact O(N^2) brute force on multi-scale bodies
/// to prove 100% recall (zero missed collisions) and zero duplicate pairs.
pub fn verify_against_bruteforce(grid: &mut HierarchicalGrid, bodies: &[Body]) -> u64 {
    grid.rebuild(bodies);
    let mut hgrid_pairs = Vec::with_capacity(512);
    grid.query_pairs(bodies, &mut hgrid_pairs);
    hgrid_pairs.sort();

    // Check zero duplicates
    for w in hgrid_pairs.windows(2) {
        if w[0] == w[1] {
            return 0xDEAD0001;
        }
    }

    // Brute-force exact pairs
    let mut exact_pairs = Vec::with_capacity(512);
    let n = bodies.len();
    for i in 0..n {
        for j in (i + 1)..n {
            if !simd_aabb_overlap(&bodies[i], &bodies[j]) {
                continue;
            }
            let rsum = bodies[i].radius + bodies[j].radius;
            if (bodies[i].pos - bodies[j].pos).length_squared() <= rsum * rsum {
                exact_pairs.push(Pair { a: i as u16, b: j as u16 });
            }
        }
    }

    if hgrid_pairs.len() != exact_pairs.len() || hgrid_pairs != exact_pairs {
        return 0xDEAD0002;
    }
    if exact_pairs.is_empty() {
        return 0xDEAD0003;
    }
    // Verify bodies actually populated all 4 grid tiers
    if grid.occupied_levels_mask != 0b1111 {
        return 0xDEAD0004;
    }
    0
}

pub fn step_multiscale_sim(
    grid: &mut HierarchicalGrid,
    bodies: &mut [Body],
    pairs: &mut Vec<Pair>,
    steps: usize,
    dt: f32,
) -> (u64, u64) {
    let mut total_pairs: u64 = 0;
    let mut total_impulses: u64 = 0;
    let bound = 40.0f32;

    for _ in 0..steps {
        for b in bodies.iter_mut() {
            b.pos += b.vel * dt;
            // Confine inside [-40, 40]^3 box
            for axis in 0..3 {
                let limit = bound - b.radius;
                if b.pos[axis] > limit {
                    b.pos[axis] = limit;
                    if b.vel[axis] > 0.0 {
                        b.vel[axis] *= -0.85;
                    }
                } else if b.pos[axis] < -limit {
                    b.pos[axis] = -limit;
                    if b.vel[axis] < 0.0 {
                        b.vel[axis] *= -0.85;
                    }
                }
            }
        }

        grid.rebuild(bodies);
        grid.query_pairs(bodies, pairs);
        total_pairs += pairs.len() as u64;

        for p in pairs.iter() {
            let i = p.a as usize;
            let j = p.b as usize;
            let diff = bodies[j].pos - bodies[i].pos;
            let d2 = diff.length_squared();
            let rsum = bodies[i].radius + bodies[j].radius;
            if d2 < rsum * rsum && d2 > 1e-10 {
                let d = d2.sqrt();
                let n = diff / d;
                let pen = rsum - d;

                let im_a = bodies[i].inv_mass;
                let im_b = bodies[j].inv_mass;
                let im_sum = im_a + im_b;

                // Positional separation proportional to inverse mass
                let corr = n * (0.4 * pen / im_sum);
                bodies[i].pos -= corr * im_a;
                bodies[j].pos += corr * im_b;

                // Elastic impulse
                let rel_v = bodies[j].vel - bodies[i].vel;
                let vn = rel_v.dot(n);
                if vn < 0.0 {
                    let j_imp = -(1.75 * vn) / im_sum;
                    let imp = n * j_imp;
                    bodies[i].vel -= imp * im_a;
                    bodies[j].vel += imp * im_b;
                    total_impulses += 1;
                }
            }
        }
    }

    (total_pairs, total_impulses)
}
