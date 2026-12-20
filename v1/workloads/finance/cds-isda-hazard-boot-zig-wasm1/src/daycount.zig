const std = @import("std");

pub const Date = struct {
    year: i32,
    month: u8,
    day: u8,

    /// Howard Hinnant civil-to-days algorithm (days since 1970-01-01).
    pub fn toDays(self: Date) i32 {
        const y: i32 = self.year - @as(i32, if (self.month <= 2) 1 else 0);
        const era: i32 = @divFloor(y, 400);
        const yoe: i32 = y - era * 400;
        const m: i32 = self.month;
        const doy: i32 = @divFloor(153 * (m + @as(i32, if (m > 2) -3 else 9)) + 2, 5) + @as(i32, self.day) - 1;
        const doe: i32 = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
        return era * 146097 + doe - 719468;
    }

    pub fn fromDays(z_in: i32) Date {
        const z = z_in + 719468;
        const era: i32 = @divFloor(z, 146097);
        const doe: i32 = z - era * 146097;
        const yoe: i32 = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
        const y: i32 = yoe + era * 400;
        const doy: i32 = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
        const mp: i32 = @divFloor(5 * doy + 2, 153);
        const d: i32 = doy - @divFloor(153 * mp + 2, 5) + 1;
        const m: i32 = mp + @as(i32, if (mp < 10) 3 else -9);
        return .{
            .year = y + @as(i32, if (m <= 2) 1 else 0),
            .month = @intCast(m),
            .day = @intCast(d),
        };
    }

    pub fn addDays(self: Date, n: i32) Date {
        return fromDays(self.toDays() + n);
    }

    /// 0 = Monday .. 6 = Sunday (1970-01-01 was Thursday = 3)
    pub fn weekday(self: Date) u8 {
        const w = @mod(self.toDays() + 3, 7);
        return @intCast(w);
    }

    pub fn isWeekend(self: Date) bool {
        const w = self.weekday();
        return w == 5 or w == 6;
    }

    pub fn adjustModifiedFollowing(self: Date) Date {
        if (!self.isWeekend()) return self;
        var d = self;
        while (d.isWeekend()) {
            d = d.addDays(1);
        }
        if (d.month != self.month) {
            d = self;
            while (d.isWeekend()) {
                d = d.addDays(-1);
            }
        }
        return d;
    }

    pub fn adjustFollowing(self: Date) Date {
        var d = self;
        while (d.isWeekend()) {
            d = d.addDays(1);
        }
        return d;
    }
};

pub fn act360(start: Date, end: Date) f64 {
    return @as(f64, @floatFromInt(end.toDays() - start.toDays())) / 360.0;
}

pub fn act365f(start: Date, end: Date) f64 {
    return @as(f64, @floatFromInt(end.toDays() - start.toDays())) / 365.0;
}

/// Previous ISDA IMM date (20th of Mar, Jun, Sep, Dec) on or before `d`.
pub fn prevImmDate(d: Date) Date {
    const imm_months = [_]u8{ 3, 6, 9, 12 };
    var idx: usize = 0;
    for (imm_months, 0..) |m, i| {
        if (d.month > m or (d.month == m and d.day >= 20)) {
            idx = i + 1;
        }
    }
    if (idx == 0) {
        return .{ .year = d.year - 1, .month = 12, .day = 20 };
    }
    return .{ .year = d.year, .month = imm_months[idx - 1], .day = 20 };
}

pub fn nextImmDate(d: Date) Date {
    const p = prevImmDate(d);
    if (p.month == 12) return .{ .year = p.year + 1, .month = 3, .day = 20 };
    return .{ .year = p.year, .month = p.month + 3, .day = 20 };
}

pub fn addMonths(d: Date, months: i32) Date {
    const total = (d.year * 12 + @as(i32, d.month - 1)) + months;
    const ny = @divFloor(total, 12);
    const nm: u8 = @intCast(@mod(total, 12) + 1);
    const max_days = daysInMonth(ny, nm);
    const nd: u8 = if (d.day > max_days) max_days else d.day;
    return .{ .year = ny, .month = nm, .day = nd };
}

fn daysInMonth(year: i32, month: u8) u8 {
    return switch (month) {
        1, 3, 5, 7, 8, 10, 12 => 31,
        4, 6, 9, 11 => 30,
        2 => if (@mod(year, 4) == 0 and (@mod(year, 100) != 0 or @mod(year, 400) == 0)) 29 else 28,
        else => 30,
    };
}

pub const CouponPeriod = struct {
    accrual_start_t: f64,
    accrual_end_t: f64,
    pay_t: f64,
    dcf: f64,
};

/// Build quarterly IMM coupon schedule from `trade_date` to unadjusted `maturity_imm`.
pub fn buildImmSchedule(
    alloc: std.mem.Allocator,
    base_date: Date,
    trade_date: Date,
    maturity_imm: Date,
) ![]CouponPeriod {
    var list: std.ArrayList(CouponPeriod) = .empty;
    var cur_unadj = prevImmDate(trade_date);
    const mat_days = maturity_imm.toDays();

    while (cur_unadj.toDays() < mat_days) {
        const next_unadj = nextImmDate(cur_unadj);
        const start_adj = if (cur_unadj.toDays() == prevImmDate(trade_date).toDays())
            cur_unadj
        else
            cur_unadj.adjustFollowing();
        const is_final = next_unadj.toDays() >= mat_days;
        const end_adj = if (is_final) maturity_imm else next_unadj.adjustFollowing();

        // ISDA standard CDS: final period includes maturity day (+1 day accrual)
        const dcf_end = if (is_final) end_adj.addDays(1) else end_adj;
        const t_start = act365f(base_date, start_adj);
        const t_end = act365f(base_date, dcf_end);
        const t_pay = act365f(base_date, end_adj);

        try list.append(alloc, .{
            .accrual_start_t = t_start,
            .accrual_end_t = t_end,
            .pay_t = t_pay,
            .dcf = act360(start_adj, dcf_end),
        });
        cur_unadj = next_unadj;
    }

    return try list.toOwnedSlice(alloc);
}
