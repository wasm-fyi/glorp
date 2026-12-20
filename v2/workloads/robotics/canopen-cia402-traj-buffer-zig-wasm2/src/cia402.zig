const std = @import("std");

pub const DriveState = enum(u8) {
    not_ready_to_switch_on = 0,
    switch_on_disabled = 1,
    ready_to_switch_on = 2,
    switched_on = 3,
    operation_enabled = 4,
    quick_stop_active = 5,
    fault_reaction_active = 6,
    fault = 7,
};

pub const OpMode = enum(i8) {
    csp = 8, // Cyclic Synchronous Position
    csv = 9, // Cyclic Synchronous Velocity
    cst = 10, // Cyclic Synchronous Torque
};

pub const CanFrame = struct {
    cob_id: u16,
    dlc: u8,
    data: [8]u8,
};

pub const Cia402Drive = struct {
    node_id: u8,
    state: DriveState,
    op_mode: OpMode,
    controlword: u16,
    statusword: u16,
    target_pos_cnt: i32,
    vel_ff_cnt_s: i32,
    torque_ff_permille: i16,
    actual_pos_cnt: i32,
    actual_vel_cnt_s: i32,
    actual_torque_permille: i16,

    pub fn init(node_id: u8) Cia402Drive {
        var d = Cia402Drive{
            .node_id = node_id,
            .state = .switch_on_disabled,
            .op_mode = .csp,
            .controlword = 0,
            .statusword = 0,
            .target_pos_cnt = 0,
            .vel_ff_cnt_s = 0,
            .torque_ff_permille = 0,
            .actual_pos_cnt = 0,
            .actual_vel_cnt_s = 0,
            .actual_torque_permille = 0,
        };
        d.updateStatusword();
        return d;
    }

    pub fn updateStatusword(self: *Cia402Drive) void {
        const base: u16 = switch (self.state) {
            .not_ready_to_switch_on => 0x0000,
            .switch_on_disabled => 0x0040,
            .ready_to_switch_on => 0x0021,
            .switched_on => 0x0023,
            .operation_enabled => 0x0027,
            .quick_stop_active => 0x0007,
            .fault_reaction_active => 0x000F,
            .fault => 0x0008,
        };
        // Bit 10 (target reached) + bit 12 (drive follows command in CSP)
        const extra: u16 = if (self.state == .operation_enabled) 0x1400 else 0x0000;
        self.statusword = base | extra;
    }

    pub fn applyControlword(self: *Cia402Drive, cw: u16) void {
        self.controlword = cw;

        // Fault reset rising edge (bit 7)
        if (self.state == .fault) {
            if ((cw & 0x0080) != 0) {
                self.state = .switch_on_disabled;
            }
            self.updateStatusword();
            return;
        }

        const sw_on = (cw & 0x0001) != 0;
        const enable_v = (cw & 0x0002) != 0;
        const quick_stop_n = (cw & 0x0004) != 0;
        const enable_op = (cw & 0x0008) != 0;

        switch (self.state) {
            .not_ready_to_switch_on => {
                self.state = .switch_on_disabled;
            },
            .switch_on_disabled => {
                // Shutdown command: xxxx x110
                if (!sw_on and enable_v and quick_stop_n) {
                    self.state = .ready_to_switch_on;
                }
            },
            .ready_to_switch_on => {
                if (!enable_v or !quick_stop_n) {
                    self.state = .switch_on_disabled;
                } else if (sw_on) {
                    self.state = if (enable_op) .operation_enabled else .switched_on;
                }
            },
            .switched_on => {
                if (!enable_v or !quick_stop_n) {
                    self.state = .switch_on_disabled;
                } else if (!sw_on) {
                    self.state = .ready_to_switch_on;
                } else if (enable_op) {
                    self.state = .operation_enabled;
                }
            },
            .operation_enabled => {
                if (!enable_v) {
                    self.state = .switch_on_disabled;
                } else if (!quick_stop_n) {
                    self.state = .quick_stop_active;
                } else if (!sw_on) {
                    self.state = .ready_to_switch_on;
                } else if (!enable_op) {
                    self.state = .switched_on;
                }
            },
            .quick_stop_active => {
                if (!enable_v) {
                    self.state = .switch_on_disabled;
                } else if (quick_stop_n and sw_on and enable_op) {
                    self.state = .operation_enabled;
                }
            },
            .fault_reaction_active => {
                self.state = .fault;
            },
            .fault => {},
        }
        self.updateStatusword();
    }

    pub fn packRpdo1(self: *const Cia402Drive) CanFrame {
        var f = CanFrame{
            .cob_id = 0x200 + @as(u16, self.node_id),
            .dlc = 8,
            .data = @splat(0),
        };
        std.mem.writeInt(u16, f.data[0..2], self.controlword, .little);
        std.mem.writeInt(i32, f.data[2..6], self.target_pos_cnt, .little);
        std.mem.writeInt(i16, f.data[6..8], self.torque_ff_permille, .little);
        return f;
    }

    pub fn packRpdo2(self: *const Cia402Drive, cycle_seq: u16) CanFrame {
        var f = CanFrame{
            .cob_id = 0x300 + @as(u16, self.node_id),
            .dlc = 8,
            .data = @splat(0),
        };
        std.mem.writeInt(i32, f.data[0..4], self.vel_ff_cnt_s, .little);
        f.data[4] = @bitCast(@intFromEnum(self.op_mode));
        f.data[5] = 0;
        std.mem.writeInt(u16, f.data[6..8], cycle_seq, .little);
        return f;
    }

    pub fn unpackRpdo1Apply(self: *Cia402Drive, f: *const CanFrame) void {
        const cw = std.mem.readInt(u16, f.data[0..2], .little);
        const pos = std.mem.readInt(i32, f.data[2..6], .little);
        const trq = std.mem.readInt(i16, f.data[6..8], .little);
        self.applyControlword(cw);
        if (self.state == .operation_enabled) {
            self.target_pos_cnt = pos;
            self.torque_ff_permille = trq;
        }
    }

    pub fn stepServoPlantAndPackTpdo1(self: *Cia402Drive) CanFrame {
        if (self.state == .operation_enabled) {
            const err = self.target_pos_cnt - self.actual_pos_cnt;
            const step_v = @divTrunc(err, 4) + @divTrunc(self.vel_ff_cnt_s, 1000);
            self.actual_pos_cnt += step_v;
            self.actual_vel_cnt_s = step_v * 1000;
            self.actual_torque_permille = self.torque_ff_permille;
        } else {
            self.actual_vel_cnt_s = 0;
            self.actual_torque_permille = 0;
        }

        var tpdo = CanFrame{
            .cob_id = 0x180 + @as(u16, self.node_id),
            .dlc = 8,
            .data = @splat(0),
        };
        std.mem.writeInt(u16, tpdo.data[0..2], self.statusword, .little);
        std.mem.writeInt(i32, tpdo.data[2..6], self.actual_pos_cnt, .little);
        std.mem.writeInt(i16, tpdo.data[6..8], self.actual_torque_permille, .little);
        return tpdo;
    }
};
