use rand_chacha::ChaCha8Rng;

use crate::genome::{rng_f32, rng_range, Genome};
use crate::innovation::InnovationTable;
use crate::phenotype::CompiledNet;

pub struct Species {
    pub id: u32,
    pub rep: Genome,
    pub members: Vec<usize>,
    pub best_fitness: f32,
    pub stagnation: u32,
    pub offspring_quota: usize,
}

pub struct TaskBatch<'a> {
    pub inputs4: &'a [&'a [[f32; 4]]],
    pub targets4: &'a [[f32; 4]],
    pub max_score: f32,
}

pub struct EvolutionStats {
    pub best_fitness: f32,
    pub best_nodes: u32,
    pub best_enabled_conns: u32,
    pub num_species: u32,
    pub generations_run: u32,
    pub predictions: Vec<f32>,
    pub total_innovations: u32,
    pub best_weight_sum: f32,
}

pub fn run_neat_task(
    num_inputs: usize,
    pop_size: usize,
    max_gens: u32,
    seed: u64,
    task: &TaskBatch<'_>,
) -> EvolutionStats {
    use rand_chacha::rand_core::SeedableRng;
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut innov = InnovationTable::new((num_inputs + 2) as u32, 0);

    let mut pop: Vec<Genome> = (0..pop_size)
        .map(|_| Genome::minimal_mlp(num_inputs, 1, &mut rng, &mut innov))
        .collect();

    let mut species_list: Vec<Species> = Vec::new();
    let mut next_species_id = 1u32;
    let mut compat_thresh = 2.6f32;
    let mut acts_buf: Vec<[f32; 4]> = Vec::with_capacity(64);
    let mut champion: Option<Genome> = None;
    let mut gens_run = 0u32;

    for gen in 0..max_gens {
        gens_run = gen + 1;
        innov.clear_generation_cache();

        // 1. Evaluate all genomes using SIMD batch-4 phenotype
        let mut gen_best_idx = 0usize;
        let mut gen_best_fit = -1.0f32;
        for (idx, g) in pop.iter_mut().enumerate() {
            let net = CompiledNet::from_genome(g);
            let mut err_sum = 0.0f32;
            for (b_idx, batch_in) in task.inputs4.iter().enumerate() {
                let mut out = [0.0f32; 4];
                net.eval_batch4(batch_in, &mut acts_buf, &mut out);
                let tgt = task.targets4[b_idx];
                for lane in 0..4 {
                    err_sum += (out[lane] - tgt[lane]).abs();
                }
            }
            let diff = (task.max_score - err_sum).max(0.0);
            let complexity_penalty = (g.conns.iter().filter(|c| c.enabled).count() as f32) * 0.002;
            g.fitness = (diff * diff + 0.01 - complexity_penalty).max(0.001);
            if g.fitness > gen_best_fit {
                gen_best_fit = g.fitness;
                gen_best_idx = idx;
            }
        }

        if champion
            .as_ref()
            .map_or(true, |c| pop[gen_best_idx].fitness > c.fitness)
        {
            champion = Some(pop[gen_best_idx].clone());
        }

        // 2. Speciation via compatibility distance
        for sp in &mut species_list {
            sp.members.clear();
        }
        for (idx, g) in pop.iter_mut().enumerate() {
            let mut placed = false;
            for sp in &mut species_list {
                let dist = Genome::compatibility_distance(g, &sp.rep, 1.0, 1.0, 0.45);
                if dist < compat_thresh {
                    g.species_id = sp.id;
                    sp.members.push(idx);
                    placed = true;
                    break;
                }
            }
            if !placed {
                let sid = next_species_id;
                next_species_id += 1;
                g.species_id = sid;
                species_list.push(Species {
                    id: sid,
                    rep: g.clone(),
                    members: vec![idx],
                    best_fitness: g.fitness,
                    stagnation: 0,
                    offspring_quota: 0,
                });
            }
        }

        species_list.retain(|sp| !sp.members.is_empty());

        // Dynamic compatibility threshold targeting 5..9 species
        if species_list.len() < 5 {
            compat_thresh = (compat_thresh - 0.25).max(0.8);
        } else if species_list.len() > 9 {
            compat_thresh += 0.25;
        }

        // 3. Explicit fitness sharing & stagnation tracking
        let mut total_avg_fit = 0.0f32;
        for sp in &mut species_list {
            let sz = sp.members.len() as f32;
            let mut sp_max = 0.0f32;
            let mut sp_sum = 0.0f32;
            for &m_idx in &sp.members {
                let f = pop[m_idx].fitness;
                if f > sp_max {
                    sp_max = f;
                }
                let adj = f / sz;
                pop[m_idx].adjusted_fitness = adj;
                sp_sum += adj;
            }
            if sp_max > sp.best_fitness + 1e-4 {
                sp.best_fitness = sp_max;
                sp.stagnation = 0;
            } else {
                sp.stagnation += 1;
            }
            // Penalize stagnant species after 14 generations (except global best species)
            if sp.stagnation > 14 && (sp_max + 1e-4 < gen_best_fit) {
                for &m_idx in &sp.members {
                    pop[m_idx].adjusted_fitness *= 0.05;
                }
                sp_sum *= 0.05;
            }
            total_avg_fit += sp_sum;
            // Pick random representative from surviving members
            let rep_idx = sp.members[rng_range(&mut rng, sp.members.len())];
            sp.rep = pop[rep_idx].clone();
        }

        // Early stop if near-perfect solution achieved after sufficient structural search
        let target_fit = task.max_score * task.max_score * 0.94;
        if gen >= 12 && gen_best_fit >= target_fit {
            break;
        }

        // 4. Offspring allocation
        let mut assigned = 0usize;
        if total_avg_fit > 1e-9 {
            for sp in &mut species_list {
                let sp_adj: f32 = sp.members.iter().map(|&i| pop[i].adjusted_fitness).sum();
                let count = ((sp_adj / total_avg_fit) * (pop_size as f32)) as usize;
                sp.offspring_quota = count;
                assigned += count;
            }
        }
        if !species_list.is_empty() {
            while assigned < pop_size {
                let idx = rng_range(&mut rng, species_list.len());
                species_list[idx].offspring_quota += 1;
                assigned += 1;
            }
        }

        // 5. Reproduce next generation
        let mut next_pop: Vec<Genome> = Vec::with_capacity(pop_size);
        for sp in &mut species_list {
            if sp.offspring_quota == 0 {
                continue;
            }
            sp.members.sort_unstable_by(|&a, &b| {
                pop[b]
                    .fitness
                    .partial_cmp(&pop[a].fitness)
                    .unwrap_or(core::cmp::Ordering::Equal)
            });

            // Elitism: preserve species champion if species has >= 3 members
            let mut produced = 0usize;
            if sp.members.len() >= 3 && sp.offspring_quota >= 1 {
                next_pop.push(pop[sp.members[0]].clone());
                produced += 1;
            }

            let pool_len = ((sp.members.len() + 1) / 2).max(1);
            while produced < sp.offspring_quota && next_pop.len() < pop_size {
                let mut child = if rng_f32(&mut rng) < 0.25 || pool_len == 1 {
                    let p = sp.members[rng_range(&mut rng, pool_len)];
                    pop[p].clone()
                } else {
                    let p1 = sp.members[rng_range(&mut rng, pool_len)];
                    let p2 = sp.members[rng_range(&mut rng, pool_len)];
                    if pop[p1].fitness >= pop[p2].fitness {
                        Genome::crossover(&pop[p1], &pop[p2], &mut rng)
                    } else {
                        Genome::crossover(&pop[p2], &pop[p1], &mut rng)
                    }
                };

                if rng_f32(&mut rng) < 0.80 {
                    child.mutate_weights(&mut rng);
                }
                if rng_f32(&mut rng) < 0.14 {
                    child.mutate_add_connection(&mut rng, &mut innov);
                }
                if rng_f32(&mut rng) < 0.07 {
                    child.mutate_add_node(&mut rng, &mut innov);
                }
                if rng_f32(&mut rng) < 0.03 {
                    child.mutate_toggle_enable(&mut rng);
                }

                next_pop.push(child);
                produced += 1;
            }
        }

        while next_pop.len() < pop_size {
            if let Some(ref champ) = champion {
                let mut c = champ.clone();
                c.mutate_weights(&mut rng);
                next_pop.push(c);
            } else {
                next_pop.push(Genome::minimal_mlp(num_inputs, 1, &mut rng, &mut innov));
            }
        }
        pop = next_pop;
    }

    let best = champion.unwrap_or_else(|| pop.remove(0));
    let net = CompiledNet::from_genome(&best);
    let mut predictions = Vec::with_capacity(task.inputs4.len() * 4);
    for batch_in in task.inputs4 {
        let mut out = [0.0f32; 4];
        net.eval_batch4(batch_in, &mut acts_buf, &mut out);
        predictions.extend_from_slice(&out);
    }

    let enabled_conns = best.conns.iter().filter(|c| c.enabled).count() as u32;
    let weight_sum: f32 = best
        .conns
        .iter()
        .filter(|c| c.enabled)
        .map(|c| c.weight)
        .sum();

    EvolutionStats {
        best_fitness: best.fitness,
        best_nodes: best.nodes.len() as u32,
        best_enabled_conns: enabled_conns,
        num_species: species_list.len() as u32,
        generations_run: gens_run,
        predictions,
        total_innovations: innov.total_innovations() + innov.total_nodes_allocated(),
        best_weight_sum: weight_sum,
    }
}
