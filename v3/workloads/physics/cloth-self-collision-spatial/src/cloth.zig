const std = @import("std");
const v3 = @import("vec3.zig");
const ccd = @import("cubic_ccd.zig");
const bvh_mod = @import("bvh.zig");

const Vec3 = v3.Vec3;
const DynamicBvh = bvh_mod.DynamicBvh;
const TriPair = bvh_mod.TriPair;
const BankContactRecord = bvh_mod.BankContactRecord;

pub const StretchConstraint = struct {
    a: u32,
    b: u32,
    rest_len: f64,
    stiffness: f64,
};

pub const ClothSim = struct {
    pos: []Vec3,
    cand_pos: []Vec3,
    vel: []Vec3,
    inv_mass: []f64,
    layer_id: []u32,
    tris: [][3]u32,
    constraints: []StretchConstraint,
    bvh: DynamicBvh,
    pair_buf: []TriPair,

    // Telemetry counters
    prox_vf_impulses: u64 = 0,
    prox_ee_impulses: u64 = 0,
    ccd_vf_impulses: u64 = 0,
    ccd_ee_impulses: u64 = 0,
    bvh_candidate_pairs: u64 = 0,
    final_close_pairs: u64 = 0,

    pub fn buildGridLayers(
        alloc: std.mem.Allocator,
        num_layers: usize,
        nx: usize,
        ny: usize,
        width: f64,
        height: f64,
        layer_gap: f64,
        orientation: u32, // 0 = vertical curtains, 1 = horizontal falling stack, 2 = twisting strip
    ) !ClothSim {
        const verts_per_layer = (nx + 1) * (ny + 1);
        const tris_per_layer = nx * ny * 2;
        const n_verts = num_layers * verts_per_layer;
        const n_tris = num_layers * tris_per_layer;

        const pos = try alloc.alloc(Vec3, n_verts);
        const cand_pos = try alloc.alloc(Vec3, n_verts);
        const vel = try alloc.alloc(Vec3, n_verts);
        const inv_mass = try alloc.alloc(f64, n_verts);
        const layer_id = try alloc.alloc(u32, n_verts);
        const tris = try alloc.alloc([3]u32, n_tris);

        // Stretch + shear + bending skip-2 springs
        const max_constraints = num_layers * (nx * (ny + 1) + (nx + 1) * ny + nx * ny * 2 + nx * (ny + 1) + (nx + 1) * ny);
        const constraints = try alloc.alloc(StretchConstraint, max_constraints);
        var c_count: usize = 0;

        const dx = width / @as(f64, @floatFromInt(nx));
        const dy = height / @as(f64, @floatFromInt(ny));

        var tri_i: usize = 0;
        for (0..num_layers) |l| {
            const base = l * verts_per_layer;
            const lf: f64 = @floatFromInt(l);
            const l_offset = (lf - 0.5 * @as(f64, @floatFromInt(num_layers - 1))) * layer_gap;

            for (0..ny + 1) |iy| {
                const yf = @as(f64, @floatFromInt(iy)) * dy - 0.5 * height;
                for (0..nx + 1) |ix| {
                    const xf = @as(f64, @floatFromInt(ix)) * dx - 0.5 * width;
                    const idx = base + iy * (nx + 1) + ix;
                    layer_id[idx] = @intCast(l);

                    if (orientation == 0) {
                        // Two vertical curtains facing each other in Z, moving inward to collide
                        const wave = 0.015 * @sin(xf * 7.0 + lf * 1.3);
                        pos[idx] = Vec3.init(xf, yf + 0.5 * height + 0.2, l_offset + wave);
                        vel[idx] = Vec3.init(0.0, 0.0, if (l == 0) 1.35 else -1.35);
                        const pinned = (iy == ny) and (ix == 0 or ix == nx or ix == nx / 2);
                        inv_mass[idx] = if (pinned) 0.0 else 1.0;
                    } else if (orientation == 1) {
                        // Horizontal stacked sheets dropping onto a curved bump
                        const ripple = 0.012 * @cos(xf * 6.0 - yf * 5.0 + lf * 1.1);
                        pos[idx] = Vec3.init(xf + 0.02 * lf, 0.42 + lf * layer_gap + ripple, yf - 0.015 * lf);
                        vel[idx] = Vec3.init(if (l % 2 == 0) 0.15 else -0.15, -0.8 - 0.45 * lf, 0.0);
                        inv_mass[idx] = 1.0;
                    } else {
                        // Horizontal elongated strip that will be twisted & compressed axially
                        const sag = 0.03 * @cos(xf * 4.0);
                        pos[idx] = Vec3.init(xf, 0.5 + sag, yf);
                        vel[idx] = Vec3.zero();
                        const pinned = (ix == 0 or ix == nx);
                        inv_mass[idx] = if (pinned) 0.0 else 1.0;
                    }
                    cand_pos[idx] = pos[idx];
                }
            }

            // Build triangles (alternating diagonal for isotropic cloth response)
            for (0..ny) |iy| {
                for (0..nx) |ix| {
                    const v00: u32 = @intCast(base + iy * (nx + 1) + ix);
                    const v10: u32 = @intCast(base + iy * (nx + 1) + (ix + 1));
                    const v01: u32 = @intCast(base + (iy + 1) * (nx + 1) + ix);
                    const v11: u32 = @intCast(base + (iy + 1) * (nx + 1) + (ix + 1));
                    if ((ix + iy) % 2 == 0) {
                        tris[tri_i] = .{ v00, v10, v11 };
                        tri_i += 1;
                        tris[tri_i] = .{ v00, v11, v01 };
                        tri_i += 1;
                    } else {
                        tris[tri_i] = .{ v00, v10, v01 };
                        tri_i += 1;
                        tris[tri_i] = .{ v10, v11, v01 };
                        tri_i += 1;
                    }
                }
            }

            // Structural stretch springs
            for (0..ny + 1) |iy| {
                for (0..nx) |ix| {
                    const a: u32 = @intCast(base + iy * (nx + 1) + ix);
                    const b: u32 = a + 1;
                    constraints[c_count] = .{ .a = a, .b = b, .rest_len = pos[b].sub(pos[a]).norm(), .stiffness = 0.85 };
                    c_count += 1;
                }
            }
            for (0..ny) |iy| {
                for (0..nx + 1) |ix| {
                    const a: u32 = @intCast(base + iy * (nx + 1) + ix);
                    const b: u32 = @intCast(base + (iy + 1) * (nx + 1) + ix);
                    constraints[c_count] = .{ .a = a, .b = b, .rest_len = pos[b].sub(pos[a]).norm(), .stiffness = 0.85 };
                    c_count += 1;
                }
            }
            // Shear springs
            for (0..ny) |iy| {
                for (0..nx) |ix| {
                    const v00: u32 = @intCast(base + iy * (nx + 1) + ix);
                    const v10: u32 = v00 + 1;
                    const v01: u32 = @intCast(base + (iy + 1) * (nx + 1) + ix);
                    const v11: u32 = v01 + 1;
                    constraints[c_count] = .{ .a = v00, .b = v11, .rest_len = pos[v11].sub(pos[v00]).norm(), .stiffness = 0.55 };
                    c_count += 1;
                    constraints[c_count] = .{ .a = v10, .b = v01, .rest_len = pos[v01].sub(pos[v10]).norm(), .stiffness = 0.55 };
                    c_count += 1;
                }
            }
            // Bending springs (2-hop)
            for (0..ny + 1) |iy| {
                var ix: usize = 0;
                while (ix + 2 <= nx) : (ix += 1) {
                    const a: u32 = @intCast(base + iy * (nx + 1) + ix);
                    const b: u32 = a + 2;
                    constraints[c_count] = .{ .a = a, .b = b, .rest_len = pos[b].sub(pos[a]).norm(), .stiffness = 0.22 };
                    c_count += 1;
                }
            }
            var iy2: usize = 0;
            while (iy2 + 2 <= ny) : (iy2 += 1) {
                for (0..nx + 1) |ix| {
                    const a: u32 = @intCast(base + iy2 * (nx + 1) + ix);
                    const b: u32 = @intCast(base + (iy2 + 2) * (nx + 1) + ix);
                    constraints[c_count] = .{ .a = a, .b = b, .rest_len = pos[b].sub(pos[a]).norm(), .stiffness = 0.22 };
                    c_count += 1;
                }
            }
        }

        const bvh = try DynamicBvh.init(alloc, n_tris);
        const pair_buf = try alloc.alloc(TriPair, 8192);

        return .{
            .pos = pos,
            .cand_pos = cand_pos,
            .vel = vel,
            .inv_mass = inv_mass,
            .layer_id = layer_id,
            .tris = tris,
            .constraints = constraints[0..c_count],
            .bvh = bvh,
            .pair_buf = pair_buf,
        };
    }

    /// Applies symmetric barycentric-weighted normal + friction impulse to a VF pair (p0 vs tri p1,p2,p3).
    fn applyVfImpulse(
        self: *ClothSim,
        v0: u32,
        v1: u32,
        v2: u32,
        v3_idx: u32,
        w1: f64,
        w2: f64,
        w3: f64,
        normal: Vec3,
        desired_rel_vn: f64,
        friction_mu: f64,
    ) void {
        const m0 = self.inv_mass[v0];
        const m1 = self.inv_mass[v1];
        const m2 = self.inv_mass[v2];
        const m3 = self.inv_mass[v3_idx];

        const denom = m0 + w1 * w1 * m1 + w2 * w2 * m2 + w3 * w3 * m3;
        if (denom < 1.0e-12) return;

        const v_tri = self.vel[v1].scale(w1).add(self.vel[v2].scale(w2)).add(self.vel[v3_idx].scale(w3));
        const v_rel = self.vel[v0].sub(v_tri);
        const vn = v_rel.dot(normal);
        const dv_n = desired_rel_vn - vn;
        if (dv_n <= 0.0) return;

        const j_n = dv_n / denom;
        var imp = normal.scale(j_n);

        // Coulomb tangential friction
        const v_tan = v_rel.sub(normal.scale(vn));
        const vt_mag = v_tan.norm();
        if (vt_mag > 1.0e-9 and friction_mu > 0.0) {
            const j_t = @min(friction_mu * j_n, vt_mag / denom);
            imp = imp.sub(v_tan.scale(j_t / vt_mag));
        }

        self.vel[v0] = self.vel[v0].add(imp.scale(m0));
        self.vel[v1] = self.vel[v1].sub(imp.scale(m1 * w1));
        self.vel[v2] = self.vel[v2].sub(imp.scale(m2 * w2));
        self.vel[v3_idx] = self.vel[v3_idx].sub(imp.scale(m3 * w3));
    }

    /// Applies symmetric weighted normal + friction impulse to an EE pair ((v0,v1) vs (v2,v3)).
    fn applyEeImpulse(
        self: *ClothSim,
        v0: u32,
        v1: u32,
        v2: u32,
        v3_idx: u32,
        s: f64,
        t: f64,
        normal: Vec3,
        desired_rel_vn: f64,
        friction_mu: f64,
    ) void {
        const a0 = 1.0 - s;
        const a1 = s;
        const b0 = 1.0 - t;
        const b1 = t;

        const m0 = self.inv_mass[v0];
        const m1 = self.inv_mass[v1];
        const m2 = self.inv_mass[v2];
        const m3 = self.inv_mass[v3_idx];

        const denom = a0 * a0 * m0 + a1 * a1 * m1 + b0 * b0 * m2 + b1 * b1 * m3;
        if (denom < 1.0e-12) return;

        const v_e0 = self.vel[v0].scale(a0).add(self.vel[v1].scale(a1));
        const v_e1 = self.vel[v2].scale(b0).add(self.vel[v3_idx].scale(b1));
        const v_rel = v_e0.sub(v_e1);
        const vn = v_rel.dot(normal);
        const dv_n = desired_rel_vn - vn;
        if (dv_n <= 0.0) return;

        const j_n = dv_n / denom;
        var imp = normal.scale(j_n);

        const v_tan = v_rel.sub(normal.scale(vn));
        const vt_mag = v_tan.norm();
        if (vt_mag > 1.0e-9 and friction_mu > 0.0) {
            const j_t = @min(friction_mu * j_n, vt_mag / denom);
            imp = imp.sub(v_tan.scale(j_t / vt_mag));
        }

        self.vel[v0] = self.vel[v0].add(imp.scale(m0 * a0));
        self.vel[v1] = self.vel[v1].add(imp.scale(m1 * a1));
        self.vel[v2] = self.vel[v2].sub(imp.scale(m2 * b0));
        self.vel[v3_idx] = self.vel[v3_idx].sub(imp.scale(m3 * b1));
    }

    /// Executes one full Bridson cloth substep:
    ///   1. External forces + XPBD stretch/shear/bend relaxation -> candidate velocities
    ///   2. Swept BVH self-collision broad-phase (Memory 1 $col_mem)
    ///   3. Proximity repulsion pass (VF + EE within cloth thickness h)
    ///   4. Iterative continuous cubic CCD pass (Provot/Bridson VF + EE cubic root-finder)
    ///   5. Position advancement + analytic collider response
    pub fn step(
        self: *ClothSim,
        dt: f64,
        thickness: f64,
        step_id: u32,
        scenario_kind: u32,
    ) void {
        const n = self.pos.len;
        const gravity = Vec3.init(0.0, -4.5, 0.0);
        const drag = 1.0 - 0.8 * dt;

        // 1. Predict candidate positions under gravity + aerodynamic forces
        for (0..n) |i| {
            if (self.inv_mass[i] == 0.0) {
                if (scenario_kind == 2) {
                    // Counter-rotate & axially compress clamped ends of twisting strip
                    const angle: f64 = if (self.pos[i].x < 0.0) 2.4 * dt else -2.4 * dt;
                    const cy = self.pos[i].y - 0.5;
                    const cz = self.pos[i].z;
                    const ca = @cos(angle);
                    const sa = @sin(angle);
                    const target_x = self.pos[i].x * (1.0 - 0.45 * dt);
                    const target = Vec3.init(target_x, 0.5 + cy * ca - cz * sa, cy * sa + cz * ca);
                    self.vel[i] = target.sub(self.pos[i]).scale(1.0 / dt);
                    self.cand_pos[i] = target;
                } else {
                    self.vel[i] = Vec3.zero();
                    self.cand_pos[i] = self.pos[i];
                }
            } else {
                var v = self.vel[i].add(gravity.scale(dt)).scale(drag);
                if (scenario_kind == 0) {
                    // Subtle opposing breeze to induce lush folding during curtain collision
                    const breeze: f64 = if (self.layer_id[i] == 0) 1.4 else -1.4;
                    v = v.add(Vec3.init(0.15 * @sin(self.pos[i].y * 5.0), 0.0, breeze).scale(dt));
                }
                self.cand_pos[i] = self.pos[i].add(v.scale(dt));
            }
        }

        // XPBD stretch/shear/bend constraint projection (4 Gauss-Seidel passes)
        var iter: u32 = 0;
        while (iter < 4) : (iter += 1) {
            for (self.constraints) |con| {
                const ma = self.inv_mass[con.a];
                const mb = self.inv_mass[con.b];
                const w_sum = ma + mb;
                if (w_sum == 0.0) continue;
                const diff = self.cand_pos[con.b].sub(self.cand_pos[con.a]);
                const len = diff.norm();
                if (len < 1.0e-12) continue;
                const corr = diff.scale(con.stiffness * (len - con.rest_len) / (len * w_sum));
                if (ma > 0.0) self.cand_pos[con.a] = self.cand_pos[con.a].add(corr.scale(ma));
                if (mb > 0.0) self.cand_pos[con.b] = self.cand_pos[con.b].sub(corr.scale(mb));
            }
        }

        // Convert relaxed candidate positions into candidate velocities for Bridson CCD
        const inv_dt = 1.0 / dt;
        for (0..n) |i| {
            self.vel[i] = self.cand_pos[i].sub(self.pos[i]).scale(inv_dt);
        }

        // 2. Proximity Repulsion Pass (thickness h)
        self.bvh.buildSwept(self.tris, self.pos, self.cand_pos, thickness * 1.25);
        const prox_pairs = self.bvh.collectSelfOverlapPairs(self.tris, self.pair_buf);
        self.bvh_candidate_pairs += prox_pairs;

        const thick_sq = thickness * thickness;
        for (self.pair_buf[0..prox_pairs]) |pair| {
            const ta = self.tris[pair.a];
            const tb = self.tris[pair.b];

            // Test vertices of A against triangle B and vertices of B against triangle A
            for (0..3) |k| {
                const va = ta[k];
                const res = v3.pointTriangleClosest(self.pos[va], self.pos[tb[0]], self.pos[tb[1]], self.pos[tb[2]]);
                if (res.dist_sq < thick_sq) {
                    const dist = @sqrt(res.dist_sq);
                    const rep_vn = 0.25 * (thickness - dist) * inv_dt;
                    self.applyVfImpulse(va, tb[0], tb[1], tb[2], res.w0, res.w1, res.w2, res.normal, rep_vn, 0.18);
                    self.prox_vf_impulses += 1;
                }
                const vb = tb[k];
                const res2 = v3.pointTriangleClosest(self.pos[vb], self.pos[ta[0]], self.pos[ta[1]], self.pos[ta[2]]);
                if (res2.dist_sq < thick_sq) {
                    const dist = @sqrt(res2.dist_sq);
                    const rep_vn = 0.25 * (thickness - dist) * inv_dt;
                    self.applyVfImpulse(vb, ta[0], ta[1], ta[2], res2.w0, res2.w1, res2.w2, res2.normal, rep_vn, 0.18);
                    self.prox_vf_impulses += 1;
                }
            }

            // Test edges of A against edges of B
            const ea = [3][2]u32{ .{ ta[0], ta[1] }, .{ ta[1], ta[2] }, .{ ta[2], ta[0] } };
            const eb = [3][2]u32{ .{ tb[0], tb[1] }, .{ tb[1], tb[2] }, .{ tb[2], tb[0] } };
            for (ea) |e1| {
                for (eb) |e2| {
                    const res = v3.segmentSegmentClosest(self.pos[e1[0]], self.pos[e1[1]], self.pos[e2[0]], self.pos[e2[1]]);
                    if (res.dist_sq < thick_sq) {
                        const dist = @sqrt(res.dist_sq);
                        const rep_vn = 0.22 * (thickness - dist) * inv_dt;
                        self.applyEeImpulse(e1[0], e1[1], e2[0], e2[1], res.s, res.t, res.normal, rep_vn, 0.18);
                        self.prox_ee_impulses += 1;
                    }
                }
            }
        }

        // 3. Iterative Continuous Cubic Collision Detection (Bridson CCD Sweeps)
        var sweep: u32 = 0;
        while (sweep < 2) : (sweep += 1) {
            for (0..n) |i| {
                self.cand_pos[i] = self.pos[i].add(self.vel[i].scale(dt));
            }
            self.bvh.buildSwept(self.tris, self.pos, self.cand_pos, thickness * 1.1);
            const ccd_pairs = self.bvh.collectSelfOverlapPairs(self.tris, self.pair_buf);
            self.bvh_candidate_pairs += ccd_pairs;

            var hits_this_sweep: u32 = 0;
            for (self.pair_buf[0..ccd_pairs]) |pair| {
                const ta = self.tris[pair.a];
                const tb = self.tris[pair.b];

                // Continuous VF tests (vertices of A vs face B, vertices of B vs face A)
                for (0..3) |k| {
                    const va = ta[k];
                    if (ccd.ccdVertexFace(
                        self.pos[va],
                        self.vel[va].scale(dt),
                        self.pos[tb[0]],
                        self.vel[tb[0]].scale(dt),
                        self.pos[tb[1]],
                        self.vel[tb[1]].scale(dt),
                        self.pos[tb[2]],
                        self.vel[tb[2]].scale(dt),
                        thickness,
                    )) |hit| {
                        self.applyVfImpulse(va, tb[0], tb[1], tb[2], hit.w1, hit.w2, hit.w3, hit.normal, 0.05 * thickness * inv_dt, 0.22);
                        self.ccd_vf_impulses += 1;
                        hits_this_sweep += 1;
                        var rec = BankContactRecord{
                            .toi = hit.toi,
                            .w0 = hit.w1,
                            .w1 = hit.w2,
                            .nx = hit.normal.x,
                            .ny = hit.normal.y,
                            .kind = 1,
                            .i0 = va,
                            .i1 = tb[0],
                            .i2 = tb[1],
                            .i3 = tb[2],
                            .step_id = step_id,
                        };
                        _ = bvh_mod.cb_push_contact(@intFromPtr(&rec));
                    }

                    const vb = tb[k];
                    if (ccd.ccdVertexFace(
                        self.pos[vb],
                        self.vel[vb].scale(dt),
                        self.pos[ta[0]],
                        self.vel[ta[0]].scale(dt),
                        self.pos[ta[1]],
                        self.vel[ta[1]].scale(dt),
                        self.pos[ta[2]],
                        self.vel[ta[2]].scale(dt),
                        thickness,
                    )) |hit| {
                        self.applyVfImpulse(vb, ta[0], ta[1], ta[2], hit.w1, hit.w2, hit.w3, hit.normal, 0.05 * thickness * inv_dt, 0.22);
                        self.ccd_vf_impulses += 1;
                        hits_this_sweep += 1;
                        var rec = BankContactRecord{
                            .toi = hit.toi,
                            .w0 = hit.w1,
                            .w1 = hit.w2,
                            .nx = hit.normal.x,
                            .ny = hit.normal.y,
                            .kind = 1,
                            .i0 = vb,
                            .i1 = ta[0],
                            .i2 = ta[1],
                            .i3 = ta[2],
                            .step_id = step_id,
                        };
                        _ = bvh_mod.cb_push_contact(@intFromPtr(&rec));
                    }
                }

                // Continuous EE tests (edges of A vs edges of B)
                const ea = [3][2]u32{ .{ ta[0], ta[1] }, .{ ta[1], ta[2] }, .{ ta[2], ta[0] } };
                const eb = [3][2]u32{ .{ tb[0], tb[1] }, .{ tb[1], tb[2] }, .{ tb[2], tb[0] } };
                for (ea) |e1| {
                    for (eb) |e2| {
                        if (ccd.ccdEdgeEdge(
                            self.pos[e1[0]],
                            self.vel[e1[0]].scale(dt),
                            self.pos[e1[1]],
                            self.vel[e1[1]].scale(dt),
                            self.pos[e2[0]],
                            self.vel[e2[0]].scale(dt),
                            self.pos[e2[1]],
                            self.vel[e2[1]].scale(dt),
                            thickness,
                        )) |hit| {
                            self.applyEeImpulse(e1[0], e1[1], e2[0], e2[1], hit.s, hit.t, hit.normal, 0.05 * thickness * inv_dt, 0.22);
                            self.ccd_ee_impulses += 1;
                            hits_this_sweep += 1;
                            var rec = BankContactRecord{
                                .toi = hit.toi,
                                .w0 = hit.s,
                                .w1 = hit.t,
                                .nx = hit.normal.x,
                                .ny = hit.normal.y,
                                .kind = 2,
                                .i0 = e1[0],
                                .i1 = e1[1],
                                .i2 = e2[0],
                                .i3 = e2[1],
                                .step_id = step_id,
                            };
                            _ = bvh_mod.cb_push_contact(@intFromPtr(&rec));
                        }
                    }
                }
            }
            if (hits_this_sweep == 0) break;
        }

        // 4. Advance positions and enforce analytic ground / obstacle colliders
        for (0..n) |i| {
            var p = self.pos[i].add(self.vel[i].scale(dt));
            if (scenario_kind == 0) {
                // Central solid sphere obstacle inducing dual-curtain draping & self-folding
                const center = Vec3.init(0.0, 0.35, 0.0);
                const radius: f64 = 0.22;
                const d = p.sub(center);
                const dist = d.norm();
                if (dist < radius and dist > 1.0e-12) {
                    const nrm = d.scale(1.0 / dist);
                    p = center.add(nrm.scale(radius));
                    const vn = self.vel[i].dot(nrm);
                    if (vn < 0.0) {
                        self.vel[i] = self.vel[i].sub(nrm.scale(vn * 1.1)).scale(0.92);
                    }
                }
            } else if (scenario_kind == 1) {
                // Undulating table surface beneath the 3-layer falling garment stack
                const floor_y = 0.08 * @cos(p.x * 3.5) * @cos(p.z * 3.5);
                if (p.y < floor_y) {
                    p.y = floor_y;
                    if (self.vel[i].y < 0.0) {
                        self.vel[i].y = -self.vel[i].y * 0.1;
                        self.vel[i].x *= 0.85;
                        self.vel[i].z *= 0.85;
                    }
                }
            } else {
                if (p.y < 0.0) {
                    p.y = 0.0;
                    if (self.vel[i].y < 0.0) self.vel[i].y = 0.0;
                }
            }
            self.pos[i] = p;
        }
    }

    pub fn kineticEnergy(self: *const ClothSim) f64 {
        var ke: f64 = 0.0;
        for (0..self.pos.len) |i| {
            if (self.inv_mass[i] > 0.0) {
                ke += 0.5 * (1.0 / self.inv_mass[i]) * self.vel[i].normSq();
            }
        }
        return ke;
    }

    /// Audits remaining close non-adjacent VF pairs at end of simulation.
    pub fn auditFinalProximity(self: *ClothSim, thickness: f64) u64 {
        self.bvh.buildSwept(self.tris, self.pos, self.pos, thickness);
        const pairs = self.bvh.collectSelfOverlapPairs(self.tris, self.pair_buf);
        const thresh_sq = (thickness * 0.5) * (thickness * 0.5);
        var close: u64 = 0;
        for (self.pair_buf[0..pairs]) |pair| {
            const ta = self.tris[pair.a];
            const tb = self.tris[pair.b];
            for (0..3) |k| {
                const res = v3.pointTriangleClosest(self.pos[ta[k]], self.pos[tb[0]], self.pos[tb[1]], self.pos[tb[2]]);
                if (res.dist_sq < thresh_sq) close += 1;
            }
        }
        self.final_close_pairs = close;
        return close;
    }
};
