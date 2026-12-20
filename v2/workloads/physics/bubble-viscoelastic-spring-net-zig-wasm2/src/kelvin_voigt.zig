const std = @import("std");
const mesh_gen = @import("mesh_gen.zig");

const Vec2 = mesh_gen.Vec2;
const SoftBodyMesh = mesh_gen.SoftBodyMesh;

pub fn computePolygonArea(m: *const SoftBodyMesh) f64 {
    var area: f64 = 0.0;
    for (m.boundary) |seg| {
        const pu = m.pos[seg.u];
        const pv = m.pos[seg.v];
        area += 0.5 * (pu.x * pv.y - pv.x * pu.y);
    }
    return area;
}

pub fn computeTotalEnergy(m: *const SoftBodyMesh, gravity: f64) f64 {
    var ke: f64 = 0.0;
    var pe_grav: f64 = 0.0;
    for (m.pos, m.vel, m.mass) |p, v, mass| {
        ke += 0.5 * mass * Vec2.lenSq(v);
        pe_grav += mass * gravity * p.y;
    }
    var pe_spring: f64 = 0.0;
    for (m.edges) |e| {
        const d = Vec2.sub(m.pos[e.v], m.pos[e.u]);
        const len = @sqrt(Vec2.lenSq(d));
        const ext = len - e.rest_len;
        pe_spring += 0.5 * e.stiffness * ext * ext;
    }
    var pe_area: f64 = 0.0;
    if (m.area_penalty_k > 0.0) {
        for (m.tris) |t| {
            const pa = m.pos[t.a];
            const pb = m.pos[t.b];
            const pc = m.pos[t.c];
            const ab = Vec2.sub(pb, pa);
            const ac = Vec2.sub(pc, pa);
            const cur_area = 0.5 * (ab.x * ac.y - ab.y * ac.x);
            const err = cur_area - t.rest_area;
            pe_area += 0.5 * m.area_penalty_k * err * err / @max(t.rest_area, 1e-6);
        }
    }
    return ke + pe_grav + pe_spring + pe_area;
}

pub fn accumulateInternalForces(m: *SoftBodyMesh, gravity: f64) void {
    // 1. Gravity + Rayleigh mass-proportional viscous damping
    for (0..m.pos.len) |i| {
        const v = m.vel[i];
        const mass = m.mass[i];
        m.force[i] = .{
            .x = -m.rayleigh_alpha * mass * v.x,
            .y = -mass * gravity - m.rayleigh_alpha * mass * v.y,
        };
    }

    // 2. Kelvin-Voigt spring + axial dashpot along every mesh edge
    for (m.edges) |e| {
        const d = Vec2.sub(m.pos[e.v], m.pos[e.u]);
        const len_sq = Vec2.lenSq(d);
        if (len_sq < 1e-16) continue;
        const len = @sqrt(len_sq);
        const dir = Vec2.scale(d, 1.0 / len);

        const stretch = len - e.rest_len;
        const rel_v = Vec2.sub(m.vel[e.v], m.vel[e.u]);
        const rel_v_axial = Vec2.dot(rel_v, dir);

        // Kelvin-Voigt constitutive law: F = k * stretch + c * v_rel_axial
        const f_mag = e.stiffness * stretch + e.damping * rel_v_axial;
        const f_vec = Vec2.scale(dir, f_mag);

        m.force[e.u] = Vec2.add(m.force[e.u], f_vec);
        m.force[e.v] = Vec2.sub(m.force[e.v], f_vec);
    }

    // 3. Ideal-gas internal pressure P = P0 * (A0 / A - 1) acting outward on membrane loop
    const area = @max(computePolygonArea(m), 0.12 * m.rest_area);
    const pressure = m.internal_pressure_k * (m.rest_area / area - 1.0);
    if (m.internal_pressure_k > 0.0) {
        for (m.boundary) |seg| {
            const pu = m.pos[seg.u];
            const pv = m.pos[seg.v];
            const edge = Vec2.sub(pv, pu);
            // Outward right-hand normal for CCW loop: (edge.y, -edge.x)
            const outward_half = Vec2{ .x = 0.5 * pressure * edge.y, .y = -0.5 * pressure * edge.x };
            m.force[seg.u] = Vec2.add(m.force[seg.u], outward_half);
            m.force[seg.v] = Vec2.add(m.force[seg.v], outward_half);
        }
    }

    // 4. Triangle area-preservation restorative forces to resist inversion
    if (m.area_penalty_k > 0.0) {
        for (m.tris) |t| {
            const pa = m.pos[t.a];
            const pb = m.pos[t.b];
            const pc = m.pos[t.c];
            const ab = Vec2.sub(pb, pa);
            const ac = Vec2.sub(pc, pa);
            const cur_area = 0.5 * (ab.x * ac.y - ab.y * ac.x);
            const err = cur_area - t.rest_area;
            if (@abs(err) < 1e-12) continue;
            // Gradient of signed area wrt vertices a, b, c
            const grad_a = Vec2{ .x = 0.5 * (pb.y - pc.y), .y = 0.5 * (pc.x - pb.x) };
            const grad_b = Vec2{ .x = 0.5 * (pc.y - pa.y), .y = 0.5 * (pa.x - pc.x) };
            const grad_c = Vec2{ .x = 0.5 * (pa.y - pb.y), .y = 0.5 * (pb.x - pa.x) };
            const coeff = -m.area_penalty_k * err / @max(t.rest_area, 1e-6);
            m.force[t.a] = Vec2.add(m.force[t.a], Vec2.scale(grad_a, coeff));
            m.force[t.b] = Vec2.add(m.force[t.b], Vec2.scale(grad_b, coeff));
            m.force[t.c] = Vec2.add(m.force[t.c], Vec2.scale(grad_c, coeff));
        }
    }
}

pub fn applyBoundaryAndObstacleContact(m: *SoftBodyMesh) void {
    const k_wall: f64 = 4500.0;
    const c_wall: f64 = 42.0;
    const mu: f64 = 0.25;

    // Inclined bumper wedge at (x=0.35, y=0.45), radius=0.42
    const obs_c = Vec2{ .x = 0.35, .y = 0.45 };
    const obs_r: f64 = 0.42;

    for (0..m.pos.len) |i| {
        const p = m.pos[i];
        const v = m.vel[i];

        // Floor y >= 0.0
        if (p.y < 0.0) {
            const pen = -p.y;
            const fn_y = @max(k_wall * pen - c_wall * v.y, 0.0);
            m.force[i].y += fn_y;
            const vt_max = mu * fn_y;
            const f_fric = std.math.clamp(-140.0 * v.x, -vt_max, vt_max);
            m.force[i].x += f_fric;
        }
        // Left & right containment walls [-2.6, 2.6]
        if (p.x < -2.6) {
            const pen = -2.6 - p.x;
            m.force[i].x += @max(k_wall * pen - c_wall * v.x, 0.0);
        } else if (p.x > 2.6) {
            const pen = p.x - 2.6;
            m.force[i].x -= @max(k_wall * pen + c_wall * v.x, 0.0);
        }

        // Rigid cylindrical peg contact
        const rel = Vec2.sub(p, obs_c);
        const d_sq = Vec2.lenSq(rel);
        if (d_sq < obs_r * obs_r and d_sq > 1e-14) {
            const d = @sqrt(d_sq);
            const n = Vec2.scale(rel, 1.0 / d);
            const pen = obs_r - d;
            const vn = Vec2.dot(v, n);
            const fn_mag = @max(k_wall * pen - c_wall * vn, 0.0);
            m.force[i] = Vec2.add(m.force[i], Vec2.scale(n, fn_mag));
        }
    }
}

pub fn applyBlobCollision(a: *SoftBodyMesh, b: *SoftBodyMesh) void {
    const contact_r: f64 = 0.09;
    const contact_r_sq = contact_r * contact_r;
    const k_rep: f64 = 1600.0;
    const c_rep: f64 = 18.0;

    for (a.boundary) |sa| {
        const ia = sa.u;
        const pa = a.pos[ia];
        const va = a.vel[ia];
        for (b.boundary) |sb| {
            const ib = sb.u;
            const diff = Vec2.sub(pa, b.pos[ib]);
            const d_sq = Vec2.lenSq(diff);
            if (d_sq < contact_r_sq and d_sq > 1e-14) {
                const d = @sqrt(d_sq);
                const n = Vec2.scale(diff, 1.0 / d);
                const pen = contact_r - d;
                const vn = Vec2.dot(Vec2.sub(va, b.vel[ib]), n);
                const f_mag = @max(k_rep * pen - c_rep * vn, 0.0);
                const f = Vec2.scale(n, f_mag);
                a.force[ia] = Vec2.add(a.force[ia], f);
                b.force[ib] = Vec2.sub(b.force[ib], f);
            }
        }
    }
}

pub fn integrateSymplecticEuler(m: *SoftBodyMesh, dt: f64) void {
    for (0..m.pos.len) |i| {
        const inv_m = m.inv_mass[i];
        m.vel[i].x += m.force[i].x * inv_m * dt;
        m.vel[i].y += m.force[i].y * inv_m * dt;
        m.pos[i].x += m.vel[i].x * dt;
        m.pos[i].y += m.vel[i].y * dt;
    }
}
