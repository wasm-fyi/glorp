const so3 = @import("so3.zig");
const Vec3 = so3.Vec3;
const Mat3 = so3.Mat3;

pub const GyroBody = struct {
    inertia: Vec3,   // Principal-axes moments of inertia (I1, I2, I3)
    omega: Vec3,     // Angular velocity in body frame
    rot: Mat3,       // Body-to-world SO(3) matrix
    com_body: Vec3,  // Pivot-to-COM offset in body frame (e.g. (0, 0, l) for gravity top)
    mass: f64,       // Mass (0 if torque-free)
    gravity_y: f64,  // Gravity acceleration along world -Y (e.g. 9.81)

    fn bodyTorque(self: *const GyroBody, r: Mat3) Vec3 {
        if (self.mass <= 0.0) return .{ .x = 0.0, .y = 0.0, .z = 0.0 };
        // Gravity force in world frame: (0, -m*g, 0); transform to body frame
        const f_world = Vec3{ .x = 0.0, .y = -self.mass * self.gravity_y, .z = 0.0 };
        const f_body = r.mulTVec(f_world);
        return self.com_body.cross(f_body);
    }

    fn eulerAccel(self: *const GyroBody, w: Vec3, r: Mat3) Vec3 {
        const iw = Vec3{
            .x = self.inertia.x * w.x,
            .y = self.inertia.y * w.y,
            .z = self.inertia.z * w.z,
        };
        const tau = self.bodyTorque(r);
        const net = tau.sub(w.cross(iw));
        return .{
            .x = net.x / self.inertia.x,
            .y = net.y / self.inertia.y,
            .z = net.z / self.inertia.z,
        };
    }

    fn dexpInv(u: Vec3, v: Vec3) Vec3 {
        const uv = u.cross(v);
        const uuv = u.cross(uv);
        return v.sub(uv.scale(0.5)).add(uuv.scale(1.0 / 12.0));
    }

    // 4th-order Munthe-Kaas Runge-Kutta (RKMK4) Lie-group integrator on SO(3) x R^3.
    pub fn stepRK4(self: *GyroBody, dt: f64) void {
        const r0 = self.rot;
        const w0 = self.omega;

        const k1_w = self.eulerAccel(w0, r0);
        const k1_r = w0;

        const th2 = k1_r.scale(0.5 * dt);
        const r1 = r0.mul(Mat3.expMap(th2));
        const w1 = w0.add(k1_w.scale(0.5 * dt));
        const k2_w = self.eulerAccel(w1, r1);
        const k2_r = dexpInv(th2, w1);

        const th3 = k2_r.scale(0.5 * dt);
        const r2 = r0.mul(Mat3.expMap(th3));
        const w2 = w0.add(k2_w.scale(0.5 * dt));
        const k3_w = self.eulerAccel(w2, r2);
        const k3_r = dexpInv(th3, w2);

        const th4 = k3_r.scale(dt);
        const r3 = r0.mul(Mat3.expMap(th4));
        const w3 = w0.add(k3_w.scale(dt));
        const k4_w = self.eulerAccel(w3, r3);
        const k4_r = dexpInv(th4, w3);

        const dw = k1_w.add(k2_w.scale(2.0)).add(k3_w.scale(2.0)).add(k4_w).scale(dt / 6.0);
        const dtheta = k1_r.add(k2_r.scale(2.0)).add(k3_r.scale(2.0)).add(k4_r).scale(dt / 6.0);

        self.omega = w0.add(dw);
        self.rot = r0.mul(Mat3.expMap(dtheta));
    }

    pub fn kineticEnergy(self: *const GyroBody) f64 {
        return 0.5 * (self.inertia.x * self.omega.x * self.omega.x +
            self.inertia.y * self.omega.y * self.omega.y +
            self.inertia.z * self.omega.z * self.omega.z);
    }

    pub fn potentialEnergy(self: *const GyroBody) f64 {
        if (self.mass <= 0.0) return 0.0;
        const com_w = self.rot.mulVec(self.com_body);
        return self.mass * self.gravity_y * com_w.y;
    }

    pub fn totalEnergy(self: *const GyroBody) f64 {
        return self.kineticEnergy() + self.potentialEnergy();
    }

    pub fn angularMomentumWorld(self: *const GyroBody) Vec3 {
        const l_body = Vec3{
            .x = self.inertia.x * self.omega.x,
            .y = self.inertia.y * self.omega.y,
            .z = self.inertia.z * self.omega.z,
        };
        return self.rot.mulVec(l_body);
    }
};
