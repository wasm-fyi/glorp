use crate::flowshop::{FlowShopInstance, TaillardWorkspace};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

#[derive(Clone)]
pub struct Individual {
    pub perm: Vec<usize>,
    pub cmax: i32,
    pub flowtime: i64,
}

/// Nawaz-Enscore-Ham (NEH) heuristic with Taillard O(n^2 m) acceleration.
pub fn neh_solve(
    inst: &FlowShopInstance,
    ws: &mut TaillardWorkspace,
    order_perturbation: Option<&mut ChaCha8Rng>,
) -> Individual {
    let n = inst.n_jobs;
    let mut jobs: Vec<usize> = (0..n).collect();
    jobs.sort_by(|&a, &b| {
        inst.job_totals[b]
            .cmp(&inst.job_totals[a])
            .then_with(|| a.cmp(&b))
    });

    if let Some(rng) = order_perturbation {
        // Local adjacent-window shuffle for diverse high-quality NEH seeds
        for i in 0..n.saturating_sub(1) {
            if (rng.next_u32() & 3) == 0 {
                let j = (i + 1 + (rng.next_u32() as usize % 3)).min(n - 1);
                jobs.swap(i, j);
            }
        }
    }

    let mut seq = Vec::with_capacity(n);
    seq.push(jobs[0]);
    for &job in &jobs[1..] {
        let (pos, _) = ws.best_insertion(inst, &seq, job);
        seq.insert(pos, job);
    }

    let (cmax, flowtime) = inst.evaluate(&seq);
    Individual {
        perm: seq,
        cmax,
        flowtime,
    }
}

/// Taillard-accelerated insertion local search: sweeps all jobs in randomized order,
/// removing job at `idx` and finding its best reinsertion among all `n` slots in O(n*m).
pub fn taillard_local_search(
    inst: &FlowShopInstance,
    ws: &mut TaillardWorkspace,
    ind: &mut Individual,
    rng: &mut ChaCha8Rng,
    max_passes: usize,
) {
    let n = inst.n_jobs;
    let mut order: Vec<usize> = (0..n).collect();
    let mut reduced = Vec::with_capacity(n);

    for _pass in 0..max_passes {
        // Fisher-Yates shuffle of job scan order
        for i in (1..n).rev() {
            let j = (rng.next_u32() as usize) % (i + 1);
            order.swap(i, j);
        }

        let mut improved = false;
        for &job in &order {
            let cur_pos = ind.perm.iter().position(|&x| x == job).unwrap();
            reduced.clear();
            reduced.extend_from_slice(&ind.perm[..cur_pos]);
            reduced.extend_from_slice(&ind.perm[cur_pos + 1..]);

            let (best_pos, best_cmax) = ws.best_insertion(inst, &reduced, job);
            if best_cmax < ind.cmax {
                reduced.insert(best_pos, job);
                ind.perm.copy_from_slice(&reduced);
                let (cmax, flowtime) = inst.evaluate(&ind.perm);
                ind.cmax = cmax;
                ind.flowtime = flowtime;
                improved = true;
            }
        }
        if !improved {
            break;
        }
    }
}

/// Order Crossover (OX1) preserving relative ordering and a contiguous slice from `p1`.
fn order_crossover(p1: &[usize], p2: &[usize], rng: &mut ChaCha8Rng) -> Vec<usize> {
    let n = p1.len();
    let mut a = (rng.next_u32() as usize) % n;
    let mut b = (rng.next_u32() as usize) % n;
    if a > b {
        core::mem::swap(&mut a, &mut b);
    }
    if b - a + 1 >= n {
        return p1.to_vec();
    }

    let mut child = vec![usize::MAX; n];
    let mut used = vec![false; n];
    for i in a..=b {
        let g = p1[i];
        child[i] = g;
        used[g] = true;
    }

    let mut write_idx = (b + 1) % n;
    for k in 0..n {
        let g = p2[(b + 1 + k) % n];
        if !used[g] {
            child[write_idx] = g;
            used[g] = true;
            write_idx = (write_idx + 1) % n;
        }
    }
    child
}

fn tournament_select<'a>(pop: &'a [Individual], rng: &mut ChaCha8Rng) -> &'a Individual {
    let i1 = (rng.next_u32() as usize) % pop.len();
    let i2 = (rng.next_u32() as usize) % pop.len();
    if pop[i1].cmax < pop[i2].cmax
        || (pop[i1].cmax == pop[i2].cmax && pop[i1].flowtime <= pop[i2].flowtime)
    {
        &pop[i1]
    } else {
        &pop[i2]
    }
}

/// Memetic Genetic Algorithm combining NEH seeds, OX crossover, insertion mutation,
/// and Taillard-accelerated local search. Returns `(neh_cmax, best_individual)`.
pub fn memetic_ga_solve(
    inst: &FlowShopInstance,
    seed: u64,
    pop_size: usize,
    generations: usize,
) -> (i32, Individual) {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut ws = TaillardWorkspace::new(inst.n_jobs, inst.m_pad);

    let mut pop = Vec::with_capacity(pop_size);
    let neh_base = neh_solve(inst, &mut ws, None);
    let neh_cmax = neh_base.cmax;
    pop.push(neh_base);

    // Seed half with perturbed NEH variants + local search, half with random permutations
    for i in 1..pop_size {
        if i < pop_size / 2 {
            let mut ind = neh_solve(inst, &mut ws, Some(&mut rng));
            taillard_local_search(inst, &mut ws, &mut ind, &mut rng, 1);
            pop.push(ind);
        } else {
            let mut perm: Vec<usize> = (0..inst.n_jobs).collect();
            for j in (1..inst.n_jobs).rev() {
                let k = (rng.next_u32() as usize) % (j + 1);
                perm.swap(j, k);
            }
            let (cmax, flowtime) = inst.evaluate(&perm);
            let mut ind = Individual {
                perm,
                cmax,
                flowtime,
            };
            taillard_local_search(inst, &mut ws, &mut ind, &mut rng, 1);
            pop.push(ind);
        }
    }

    pop.sort_by(|a, b| a.cmax.cmp(&b.cmax).then_with(|| a.flowtime.cmp(&b.flowtime)));

    for _gen in 0..generations {
        let mut offspring_pool = Vec::with_capacity(pop_size / 2);
        for _ in 0..(pop_size / 2) {
            let p1 = tournament_select(&pop, &mut rng);
            let p2 = tournament_select(&pop, &mut rng);
            let mut child_perm = order_crossover(&p1.perm, &p2.perm, &mut rng);

            // Insertion mutation (30% chance)
            if (rng.next_u32() % 10) < 3 {
                let src = (rng.next_u32() as usize) % inst.n_jobs;
                let dst = (rng.next_u32() as usize) % inst.n_jobs;
                let job = child_perm.remove(src);
                child_perm.insert(dst, job);
            }

            let (cmax, flowtime) = inst.evaluate(&child_perm);
            let mut child = Individual {
                perm: child_perm,
                cmax,
                flowtime,
            };
            taillard_local_search(inst, &mut ws, &mut child, &mut rng, 2);
            offspring_pool.push(child);
        }

        // Elitist merge with duplicate-schedule avoidance
        for child in offspring_pool {
            let dup = pop
                .iter()
                .any(|ind| ind.cmax == child.cmax && ind.perm == child.perm);
            if !dup {
                let worst = pop.len() - 1;
                if child.cmax < pop[worst].cmax
                    || (child.cmax == pop[worst].cmax && child.flowtime < pop[worst].flowtime)
                {
                    pop[worst] = child;
                    pop.sort_by(|a, b| {
                        a.cmax
                            .cmp(&b.cmax)
                            .then_with(|| a.flowtime.cmp(&b.flowtime))
                    });
                }
            }
        }
    }

    (neh_cmax, pop.into_iter().next().unwrap())
}
