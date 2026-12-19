use crate::d3q19::{cidx, feq_single, CELLS, CX, CY, CZ, NX, NY, NZ, Q};
use crate::vof_surface::{vof_store_cell, VofLbmDomain, FLAG_FLUID, FLAG_GAS, FLAG_IFACE, FLAG_SOLID};

/// Handle interface-to-fluid (eps > 1) and interface-to-gas (eps < 0) topological transitions,
/// neighbor gas activation, and excess mass redistribution across Memory 1.
pub fn update_vof_states(dom: &mut VofLbmDomain) {
    for i in 0..CELLS {
        dom.excess_mass[i] = 0.0;
    }

    let mut to_fluid: Vec<usize> = Vec::new();
    let mut to_gas: Vec<usize> = Vec::new();

    for z in 1..(NZ - 1) {
        for y in 1..(NY - 1) {
            for x in 1..(NX - 1) {
                let id = cidx(x, y, z);
                if dom.flags[id] != FLAG_IFACE {
                    continue;
                }
                if dom.eps[id] > 1.002 {
                    to_fluid.push(id);
                } else if dom.eps[id] < -0.002 {
                    to_gas.push(id);
                }
            }
        }
    }

    // Activate GAS neighbors of cells becoming FLUID
    for &id in &to_fluid {
        let x = id % NX;
        let y = (id / NX) % NY;
        let z = id / (NX * NY);

        let ex = dom.mass[id] - dom.rho[id];
        dom.excess_mass[id] += ex.max(0.0);
        dom.flags[id] = FLAG_FLUID;
        dom.eps[id] = 1.0;
        dom.mass[id] = dom.rho[id];

        for q in 1..Q {
            let nx_i = (x as i32 + CX[q]) as usize;
            let ny_i = (y as i32 + CY[q]) as usize;
            let nz_i = (z as i32 + CZ[q]) as usize;
            let nid = cidx(nx_i, ny_i, nz_i);
            if dom.flags[nid] == FLAG_GAS {
                dom.flags[nid] = FLAG_IFACE;
                dom.rho[nid] = dom.rho[id];
                dom.ux[nid] = dom.ux[id];
                dom.uy[nid] = dom.uy[id];
                dom.uz[nid] = dom.uz[id];
                dom.eps[nid] = 0.05;
                dom.mass[nid] = 0.05 * dom.rho[nid];
                for k in 0..Q {
                    dom.f[nid * Q + k] = feq_single(dom.rho[nid], dom.ux[nid], dom.uy[nid], dom.uz[nid], k);
                }
            }
        }
    }

    // Convert emptied INTERFACE cells to GAS and convert FLUID neighbors to INTERFACE
    for &id in &to_gas {
        let x = id % NX;
        let y = (id / NX) % NY;
        let z = id / (NX * NY);

        dom.excess_mass[id] += dom.mass[id];
        dom.flags[id] = FLAG_GAS;
        dom.eps[id] = 0.0;
        dom.mass[id] = 0.0;

        for q in 1..Q {
            let nx_i = (x as i32 + CX[q]) as usize;
            let ny_i = (y as i32 + CY[q]) as usize;
            let nz_i = (z as i32 + CZ[q]) as usize;
            let nid = cidx(nx_i, ny_i, nz_i);
            if dom.flags[nid] == FLAG_FLUID {
                dom.flags[nid] = FLAG_IFACE;
                dom.eps[nid] = 0.95;
                dom.mass[nid] = 0.95 * dom.rho[nid];
            }
        }
    }

    // Redistribute excess mass onto neighboring interface cells
    for z in 1..(NZ - 1) {
        for y in 1..(NY - 1) {
            for x in 1..(NX - 1) {
                let id = cidx(x, y, z);
                let ex = dom.excess_mass[id];
                if ex == 0.0 {
                    continue;
                }
                let mut cnt = 0;
                for q in 1..Q {
                    let nx_i = (x as i32 + CX[q]) as usize;
                    let ny_i = (y as i32 + CY[q]) as usize;
                    let nz_i = (z as i32 + CZ[q]) as usize;
                    if dom.flags[cidx(nx_i, ny_i, nz_i)] == FLAG_IFACE {
                        cnt += 1;
                    }
                }
                if cnt > 0 {
                    let share = ex / (cnt as f32);
                    for q in 1..Q {
                        let nx_i = (x as i32 + CX[q]) as usize;
                        let ny_i = (y as i32 + CY[q]) as usize;
                        let nz_i = (z as i32 + CZ[q]) as usize;
                        let nid = cidx(nx_i, ny_i, nz_i);
                        if dom.flags[nid] == FLAG_IFACE {
                            dom.mass[nid] = (dom.mass[nid] + share).clamp(0.0, 1.2);
                            dom.eps[nid] = (dom.mass[nid] / dom.rho[nid]).clamp(0.0, 1.2);
                        }
                    }
                }
            }
        }
    }

    // Sync cell states & fill fractions into Memory 1 ($vof_flag_mem)
    for id in 0..CELLS {
        let fl = dom.flags[id];
        if fl != FLAG_SOLID {
            unsafe { vof_store_cell(id as i32, fl as i32, dom.eps[id], dom.mass[id]) };
        }
    }
}
