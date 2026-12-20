module main;

import mem;
import sparse;
import iram;

iram::ArnoldiWorkspace g_ws;

fn ulong fold_result(ulong h, iram::IramResult* res) {
    h = mem::fnv_mix_u64(h, (ulong)res.k_req);
    h = mem::fnv_mix_u64(h, (ulong)res.converged);
    for (uint i = 0; i < res.k_req; i++) {
        // Fold eigenvalue real part and |im| (canonical across conjugate ordering)
        h = mem::fnv_mix_d(h, res.eig_re[i]);
        h = mem::fnv_mix_d(h, mem::fabs_d(res.eig_im[i]));
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong digest = 0xcbf29ce484222325;
    iram::IramResult res;

    // Problem 1: 16x16 (N = 256) 2D nonsymmetric convection-diffusion operator, LM target
    sparse::build_convection_diffusion_2d(&g_ws.mat, 16, 16, 24.0, 2.5);
    iram::run_iram(&g_ws, 6, 22, iram::TARGET_LM, 28, 1e-8, 0x123456789abcdef0, &res);
    if (res.ortho_error > 1e-10 || res.max_eig_residual > 1e-5) {
        return 0xDEAD000100000000 | (ulong)res.converged;
    }
    digest = fold_result(digest, &res);

    // Problem 2: 20x20 (N = 400) strong swirling convection-diffusion operator, LR target
    sparse::build_convection_diffusion_2d(&g_ws.mat, 20, 20, 40.0, 1.0);
    iram::run_iram(&g_ws, 6, 24, iram::TARGET_LR, 32, 1e-8, 0x0fedcba987654321, &res);
    if (res.ortho_error > 1e-10 || res.max_eig_residual > 1e-5) {
        return 0xDEAD000200000000 | (ulong)res.converged;
    }
    digest = fold_result(digest, &res);

    // Problem 3: 320x320 nonsymmetric skew-coupled sparse network operator, LM target
    sparse::build_skew_coupled_operator(&g_ws.mat, 320, 0x9e3779b97f4a7c15);
    iram::run_iram(&g_ws, 8, 24, iram::TARGET_LM, 30, 1e-8, 0x5555aaaa3333cccc, &res);
    if (res.ortho_error > 1e-10 || res.max_eig_residual > 1e-5) {
        return 0xDEAD000300000000 | (ulong)res.converged;
    }
    digest = fold_result(digest, &res);

    return digest;
}
