mod csa_collateral;
mod curves;
mod market_mc;
mod trades;
mod xva;

use xxhash_rust::xxh3::xxh3_64;

use csa_collateral::{apply_csa_collateral, default_csa_specs, NettingSetCube, NUM_NETTING_SETS};
use curves::CreditCurve;
use market_mc::{simulate_path_cube, MarketEnv, PathCube, NUM_DATES, NUM_PATHS, SIM_DATES};
use trades::{accumulate_trade_mtm, build_portfolio, Trade};
use xva::{compute_xva, XvaReport};

const MC_SEED: u64 = 0x5856_415F_4356_4132;

fn evaluate_all_netting_sets(
    env: &MarketEnv,
    portfolio: &[Trade],
    cpty_curves: &[CreditCurve; NUM_NETTING_SETS],
    bank_curve: &CreditCurve,
    cube: &mut PathCube,
    ns_cubes: &mut [NettingSetCube; NUM_NETTING_SETS],
) -> [XvaReport; NUM_NETTING_SETS] {
    simulate_path_cube(env, cube, MC_SEED);
    for ns in ns_cubes.iter_mut() {
        ns.clear_mtm();
    }

    for d in 0..NUM_DATES {
        let t = SIM_DATES[d];
        let row = d * NUM_PATHS;
        for tr in portfolio {
            let slice = &mut ns_cubes[tr.netting_set].mtm[row..row + NUM_PATHS];
            accumulate_trade_mtm(tr, env, cube, d, t, slice);
        }
    }

    let csa_specs = default_csa_specs();
    let funding_spreads = [65.0, 55.0, 85.0]; // bps per netting set

    let mut reports = [
        XvaReport::default(),
        XvaReport::default(),
        XvaReport::default(),
    ];
    for i in 0..NUM_NETTING_SETS {
        apply_csa_collateral(&csa_specs[i], &mut ns_cubes[i]);
        reports[i] = compute_xva(
            cube,
            &ns_cubes[i],
            &csa_specs[i],
            &cpty_curves[i],
            bank_curve,
            funding_spreads[i],
        );
    }
    reports
}

#[inline]
fn quantize_dollars(v: f64) -> i64 {
    // Round to nearest dollar ($1) so tiny last-bit rounding differences never perturb hashing
    let scaled = v.clamp(-1e15, 1e15);
    if scaled >= 0.0 {
        (scaled + 0.5) as i64
    } else {
        (scaled - 0.5) as i64
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let base_env = MarketEnv::base();
    let portfolio = build_portfolio();

    // Bootstrap 3 counterparty CDS curves + own-bank CDS curve
    let cds_tenors = [0.5, 1.0, 3.0, 5.0, 7.0, 10.0];
    let cpty_spreads: [[f64; 6]; NUM_NETTING_SETS] = [
        [75.0, 92.0, 128.0, 155.0, 172.0, 185.0],   // NS0: BBB+ Dealer
        [48.0, 60.0, 84.0, 102.0, 114.0, 125.0],    // NS1: A- Prime Broker
        [145.0, 185.0, 240.0, 285.0, 310.0, 330.0], // NS2: BB+ Corporate
    ];
    let wwr_betas = [0.45, 0.30, 0.70];
    let cpty_curves = [
        CreditCurve::bootstrap_from_cds(cds_tenors, cpty_spreads[0], 0.40, wwr_betas[0], &base_env.curves[0]),
        CreditCurve::bootstrap_from_cds(cds_tenors, cpty_spreads[1], 0.40, wwr_betas[1], &base_env.curves[0]),
        CreditCurve::bootstrap_from_cds(cds_tenors, cpty_spreads[2], 0.35, wwr_betas[2], &base_env.curves[0]),
    ];
    let bank_curve = CreditCurve::bootstrap_from_cds(
        cds_tenors,
        [38.0, 48.0, 68.0, 82.0, 94.0, 105.0],
        0.40,
        0.25,
        &base_env.curves[0],
    );

    let mut cube = PathCube::new();
    let mut ns_cubes = [
        NettingSetCube::new(),
        NettingSetCube::new(),
        NettingSetCube::new(),
    ];

    // 1. Base XVA valuation across all 3 netting sets
    let base_reports = evaluate_all_netting_sets(
        &base_env,
        &portfolio,
        &cpty_curves,
        &bank_curve,
        &mut cube,
        &mut ns_cubes,
    );

    // 2. Credit Spread CS01 sensitivity (+10bp parallel CDS bump across counterparties)
    let bumped_cpty_curves = [
        CreditCurve::bootstrap_from_cds(cds_tenors, cpty_spreads[0].map(|s| s + 10.0), 0.40, wwr_betas[0], &base_env.curves[0]),
        CreditCurve::bootstrap_from_cds(cds_tenors, cpty_spreads[1].map(|s| s + 10.0), 0.40, wwr_betas[1], &base_env.curves[0]),
        CreditCurve::bootstrap_from_cds(cds_tenors, cpty_spreads[2].map(|s| s + 10.0), 0.35, wwr_betas[2], &base_env.curves[0]),
    ];
    let csa_specs = default_csa_specs();
    let funding_spreads = [65.0, 55.0, 85.0];
    let mut cs01_cva = [0.0f64; NUM_NETTING_SETS];
    for i in 0..NUM_NETTING_SETS {
        let r_cs = compute_xva(
            &cube,
            &ns_cubes[i],
            &csa_specs[i],
            &bumped_cpty_curves[i],
            &bank_curve,
            funding_spreads[i],
        );
        cs01_cva[i] = (r_cs.cva_bilateral - base_reports[i].cva_bilateral) / 10.0;
    }

    // 3. IR DV01 sensitivity (+10bp parallel USD & EUR curve shift with full path re-simulation)
    let mut ir_env = base_env.clone();
    ir_env.curves[0] = ir_env.curves[0].with_parallel_shift(10.0);
    ir_env.curves[1] = ir_env.curves[1].with_parallel_shift(10.0);
    let ir_reports = evaluate_all_netting_sets(
        &ir_env,
        &portfolio,
        &cpty_curves,
        &bank_curve,
        &mut cube,
        &mut ns_cubes,
    );

    // 4. FX Delta sensitivity (+1% EURUSD & USDJPY spot bump with full path re-simulation)
    let mut fx_env = base_env.clone();
    fx_env.fx_spot[0] *= 1.01;
    fx_env.fx_spot[1] *= 1.01;
    let fx_reports = evaluate_all_netting_sets(
        &fx_env,
        &portfolio,
        &cpty_curves,
        &bank_curve,
        &mut cube,
        &mut ns_cubes,
    );

    // Pack all XVA figures, exposure profiles, and sensitivities into a deterministic byte buffer
    let mut payload = Vec::with_capacity(1024);
    for i in 0..NUM_NETTING_SETS {
        let b = &base_reports[i];
        let dv01 = (ir_reports[i].cva_bilateral - b.cva_bilateral) / 10.0;
        let fx_delta = fx_reports[i].cva_bilateral - b.cva_bilateral;
        let metrics = [
            b.cva_unilateral,
            b.cva_bilateral,
            b.dva_bilateral,
            b.cva_wwr,
            b.fva_fca,
            b.fva_fba,
            b.colva,
            b.epe,
            b.ene,
            b.effective_epe,
            b.peak_pfe_95,
            b.peak_pfe_975,
            b.peak_pfe_99,
            cs01_cva[i],
            dv01,
            fx_delta,
        ];
        for m in metrics {
            payload.extend_from_slice(&quantize_dollars(m).to_le_bytes());
        }
        // Sample every 4th tenor of EE, ENE, and PFE 97.5% curves
        for d in (0..NUM_DATES).step_by(4) {
            payload.extend_from_slice(&quantize_dollars(b.ee_profile[d]).to_le_bytes());
            payload.extend_from_slice(&quantize_dollars(b.ene_profile[d]).to_le_bytes());
            payload.extend_from_slice(&quantize_dollars(b.pfe975_profile[d]).to_le_bytes());
        }
    }

    xxh3_64(&payload)
}
