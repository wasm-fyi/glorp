#![no_std]

mod gait;
mod riccati;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use gait::{FootstepQueue, PreviewBuffer, MAX_TRAJ_STEPS};
use riccati::{LipmPreviewController, PreviewAxisState};
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

struct GaitWorkspace {
    ref_x: [f64; MAX_TRAJ_STEPS],
    ref_y: [f64; MAX_TRAJ_STEPS],
    preview: PreviewBuffer,
}

static WORKSPACE: StateCell<GaitWorkspace> = StateCell(UnsafeCell::new(GaitWorkspace {
    ref_x: [0.0; MAX_TRAJ_STEPS],
    ref_y: [0.0; MAX_TRAJ_STEPS],
    preview: PreviewBuffer {
        buf_x: [0.0; riccati::PREVIEW_LEN + 1],
        buf_y: [0.0; riccati::PREVIEW_LEN + 1],
    },
}));

#[inline(always)]
fn qf64(v: f64, scale: f64) -> i64 {
    let c = v.clamp(-1e6, 1e6) * scale;
    (if c >= 0.0 { c + 0.5 } else { c - 0.5 }) as i64
}

fn build_mission(kind: usize) -> FootstepQueue {
    let mut q = FootstepQueue::new();
    match kind {
        0 => {
            // Straight forward walk with initial weight-shift & terminal double-support stop
            q.push(0.0, 0.0, 0.60, 0.25);
            q.push(0.0, -0.09, 0.55, 0.22);
            for i in 1..=8 {
                let x = 0.28 * (i as f64);
                let y = if i % 2 == 1 { 0.09 } else { -0.09 };
                q.push(x, y, 0.55, 0.22);
            }
            q.push(2.24, 0.0, 0.80, 0.30);
        }
        1 => {
            // Curved turning & lateral sidestepping around an obstacle
            q.push(0.0, 0.0, 0.55, 0.25);
            q.push(0.0, -0.09, 0.50, 0.22);
            let mut x = 0.0;
            let mut y = 0.0;
            let mut yaw = 0.0;
            for i in 1..=12 {
                yaw += if i <= 6 { 0.14 } else { -0.10 };
                let step_len = 0.24;
                x += step_len * libm::cos(yaw);
                y += step_len * libm::sin(yaw);
                let lat = if i % 2 == 1 { 0.09 } else { -0.09 };
                let fx = x - lat * libm::sin(yaw);
                let fy = y + lat * libm::cos(yaw);
                q.push(fx, fy, 0.55, 0.22);
            }
            q.push(x, y, 0.75, 0.28);
        }
        _ => {
            // Brisk variable-cadence walk with mid-walk pause and lateral shift
            q.push(0.0, 0.0, 0.50, 0.22);
            q.push(0.0, -0.09, 0.50, 0.22);
            q.push(0.24, 0.09, 0.50, 0.22);
            q.push(0.52, -0.09, 0.50, 0.22);
            q.push(0.80, 0.09, 0.50, 0.22);
            q.push(1.02, 0.22, 0.55, 0.22);
            q.push(1.02, 0.04, 0.55, 0.22);
            q.push(1.32, 0.22, 0.52, 0.22);
            q.push(1.62, 0.04, 0.52, 0.22);
            q.push(1.62, 0.13, 0.75, 0.30);
        }
    }
    q
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *WORKSPACE.0.get() };

    const DT: f64 = 0.005;
    const Z_C: f64 = 0.80;
    const G: f64 = 9.81;

    let Some(ctrl) = LipmPreviewController::solve(DT, Z_C, G, 1.0, 1.0e-6) else {
        return 0xDEAD_0001_0000_0001;
    };
    if ctrl.dare_residual > 1e-8 {
        return 0xDEAD_0001_0000_0002;
    }

    let mut hasher = Xxh64::new(0x5A4D_504C_4950_4D31);
    hasher.update(&qf64(ctrl.ks, 65536.0).to_le_bytes());
    for i in 0..3 {
        hasher.update(&qf64(ctrl.kx[i], 65536.0).to_le_bytes());
    }
    for j in (0..riccati::PREVIEW_LEN).step_by(16) {
        hasher.update(&qf64(ctrl.gp[j], 65536.0).to_le_bytes());
    }

    for mission in 0..3 {
        let queue = build_mission(mission);
        let n_steps = queue.build_zmp_reference(DT, &mut ws.ref_x, &mut ws.ref_y);
        if n_steps < 200 {
            return 0xDEAD_0002_0000_0000 | (mission as u64);
        }

        let mut sx = PreviewAxisState::new(ws.ref_x[0]);
        let mut sy = PreviewAxisState::new(ws.ref_y[0]);

        let mut max_zmp_err = 0.0;

        for k in 0..n_steps {
            ws.preview.load_window(&ws.ref_x, &ws.ref_y, k);
            let px = sx.step(&ctrl, &ws.preview.buf_x);
            let py = sy.step(&ctrl, &ws.preview.buf_y);

            // Check ZMP tracking error against shifted reference (preview tracks p_ref_{k+1})
            let err_x = libm::fabs(px - ws.ref_x[k + 1]);
            let err_y = libm::fabs(py - ws.ref_y[k + 1]);
            if err_x > max_zmp_err {
                max_zmp_err = err_x;
            }
            if err_y > max_zmp_err {
                max_zmp_err = err_y;
            }

            if k % 5 == 0 {
                let rec = [
                    qf64(sx.x[0], 65536.0),
                    qf64(sx.x[1], 65536.0),
                    qf64(sx.x[2], 65536.0),
                    qf64(sy.x[0], 65536.0),
                    qf64(sy.x[1], 65536.0),
                    qf64(sy.x[2], 65536.0),
                    qf64(px, 65536.0),
                    qf64(py, 65536.0),
                ];
                for val in rec {
                    hasher.update(&val.to_le_bytes());
                }
            }
        }

        // Humanoid foot sole tolerance check (ZMP error must stay well inside sole)
        if max_zmp_err > 0.05 {
            return 0xDEAD_0003_0000_0000 | (mission as u64);
        }
    }

    hasher.digest()
}
