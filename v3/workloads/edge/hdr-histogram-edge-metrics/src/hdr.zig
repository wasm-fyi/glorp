const std = @import("std");

pub const HdrHistogram = struct {
    lowest_discernible_value: u64,
    highest_trackable_value: u64,
    unit_magnitude: u6,
    sub_bucket_half_count_magnitude: u6,
    sub_bucket_half_count: u32,
    sub_bucket_count: u32,
    sub_bucket_mask: u64,
    bucket_count: u32,
    leading_zero_count_base: u6,
    total_count: u64,
    min_non_zero: u64,
    max_value: u64,
    counts: []u64,

    pub fn init(
        allocator: std.mem.Allocator,
        lowest_discernible_value: u64,
        highest_trackable_value: u64,
        significant_digits: u3,
    ) !HdrHistogram {
        const largest_value_with_single_unit_res: u64 = 2 * std.math.pow(u64, 10, significant_digits);
        const sub_bucket_count_magnitude_raw = ceilLog2(largest_value_with_single_unit_res);
        const sub_bucket_half_count_magnitude: u6 = if (sub_bucket_count_magnitude_raw > 1)
            @intCast(sub_bucket_count_magnitude_raw - 1)
        else
            0;

        const unit_magnitude: u6 = @intCast(floorLog2(lowest_discernible_value));
        const sub_bucket_count: u32 = @as(u32, 1) << @intCast(sub_bucket_half_count_magnitude + 1);
        const sub_bucket_half_count: u32 = sub_bucket_count >> 1;
        const sub_bucket_mask: u64 = (@as(u64, sub_bucket_count) - 1) << unit_magnitude;

        // Calculate number of buckets needed to cover highest_trackable_value
        var buckets_needed: u32 = 1;
        var smallest_untrackable: u64 = @as(u64, sub_bucket_count) << unit_magnitude;
        while (smallest_untrackable <= highest_trackable_value) {
            smallest_untrackable <<= 1;
            buckets_needed += 1;
        }

        const counts_len: usize = (@as(usize, buckets_needed) + 1) * (@as(usize, sub_bucket_count) >> 1);
        const counts = try allocator.alloc(u64, counts_len);
        @memset(counts, 0);

        const leading_zero_count_base: u6 = @intCast(64 - @as(u7, unit_magnitude) - @as(u7, sub_bucket_half_count_magnitude) - 1);

        return .{
            .lowest_discernible_value = lowest_discernible_value,
            .highest_trackable_value = highest_trackable_value,
            .unit_magnitude = unit_magnitude,
            .sub_bucket_half_count_magnitude = sub_bucket_half_count_magnitude,
            .sub_bucket_half_count = sub_bucket_half_count,
            .sub_bucket_count = sub_bucket_count,
            .sub_bucket_mask = sub_bucket_mask,
            .bucket_count = buckets_needed,
            .leading_zero_count_base = leading_zero_count_base,
            .total_count = 0,
            .min_non_zero = std.math.maxInt(u64),
            .max_value = 0,
            .counts = counts,
        };
    }

    fn floorLog2(v: u64) u32 {
        if (v <= 1) return 0;
        return 63 - @as(u32, @clz(v));
    }

    fn ceilLog2(v: u64) u32 {
        if (v <= 1) return 0;
        return 64 - @as(u32, @clz(v - 1));
    }

    inline fn getBucketIndex(self: *const HdrHistogram, value: u64) u32 {
        const pow2_ceiling: u32 = 64 - @as(u32, @clz(value | self.sub_bucket_mask));
        return pow2_ceiling - (@as(u32, self.unit_magnitude) + @as(u32, self.sub_bucket_half_count_magnitude) + 1);
    }

    inline fn getSubBucketIndex(self: *const HdrHistogram, value: u64, bucket_index: u32) u32 {
        const shift: u6 = @intCast(@as(u32, self.unit_magnitude) + bucket_index);
        return @intCast(value >> shift);
    }

    inline fn countsArrayIndex(self: *const HdrHistogram, bucket_index: u32, sub_bucket_index: u32) usize {
        const bucket_base_index: usize = (@as(usize, bucket_index) + 1) << @intCast(self.sub_bucket_half_count_magnitude);
        return @intCast(@as(isize, @intCast(bucket_base_index)) + (@as(isize, @intCast(sub_bucket_index)) - @as(isize, @intCast(self.sub_bucket_half_count))));
    }

    inline fn countsIndexFor(self: *const HdrHistogram, value: u64) usize {
        const b = self.getBucketIndex(value);
        const sb = self.getSubBucketIndex(value, b);
        return self.countsArrayIndex(b, sb);
    }

    pub fn valueFromIndex(self: *const HdrHistogram, bucket_index: u32, sub_bucket_index: u32) u64 {
        const shift: u6 = @intCast(@as(u32, self.unit_magnitude) + bucket_index);
        return @as(u64, sub_bucket_index) << shift;
    }

    pub fn sizeOfEquivalentValueRange(self: *const HdrHistogram, value: u64) u64 {
        const b = self.getBucketIndex(value);
        const shift: u6 = @intCast(@as(u32, self.unit_magnitude) + b);
        return @as(u64, 1) << shift;
    }

    pub fn highestEquivalentValue(self: *const HdrHistogram, value: u64) u64 {
        const b = self.getBucketIndex(value);
        const sb = self.getSubBucketIndex(value, b);
        const low = self.valueFromIndex(b, sb);
        return low + self.sizeOfEquivalentValueRange(low) - 1;
    }

    pub fn medianEquivalentValue(self: *const HdrHistogram, value: u64) u64 {
        const b = self.getBucketIndex(value);
        const sb = self.getSubBucketIndex(value, b);
        const low = self.valueFromIndex(b, sb);
        return low + (self.sizeOfEquivalentValueRange(low) >> 1);
    }

    pub fn recordValue(self: *HdrHistogram, raw_value: u64) void {
        self.recordValueWithCount(raw_value, 1);
    }

    pub fn recordValueWithCount(self: *HdrHistogram, raw_value: u64, count: u64) void {
        const val = @min(raw_value, self.highest_trackable_value);
        const idx = self.countsIndexFor(val);
        if (idx < self.counts.len) {
            self.counts[idx] += count;
            self.total_count += count;
            if (val > 0 and val < self.min_non_zero) self.min_non_zero = val;
            if (val > self.max_value) self.max_value = val;
        }
    }

    // Coordinated-omission backfill: records synthetic samples at expected_interval steps
    pub fn recordValueWithExpectedInterval(self: *HdrHistogram, raw_value: u64, expected_interval: u64) void {
        self.recordValue(raw_value);
        if (expected_interval == 0 or raw_value <= expected_interval) return;
        var missing: u64 = raw_value - expected_interval;
        while (missing >= expected_interval) {
            self.recordValue(missing);
            missing -= expected_interval;
        }
    }

    pub fn valueAtPercentile(self: *const HdrHistogram, percentile: f64) u64 {
        if (self.total_count == 0) return 0;
        const p = @max(0.0, @min(100.0, percentile));
        const raw_target: u64 = @intFromFloat(@ceil((p / 100.0) * @as(f64, @floatFromInt(self.total_count))));
        const count_at_percentile = @max(@as(u64, 1), raw_target);

        var running: u64 = 0;
        var b: u32 = 0;
        while (b < self.bucket_count) : (b += 1) {
            var sb: u32 = if (b == 0) 0 else self.sub_bucket_half_count;
            while (sb < self.sub_bucket_count) : (sb += 1) {
                const idx = self.countsArrayIndex(b, sb);
                if (idx >= self.counts.len) break;
                const c = self.counts[idx];
                if (c > 0) {
                    running += c;
                    if (running >= count_at_percentile) {
                        const v = self.valueFromIndex(b, sb);
                        return if (p == 0.0) v else self.highestEquivalentValue(v);
                    }
                }
            }
        }
        return self.max_value;
    }

    pub const Stats = struct {
        mean: f64,
        stddev: f64,
        recorded_buckets: u64,
        weighted_sum: u64,
    };

    pub fn computeStats(self: *const HdrHistogram) Stats {
        if (self.total_count == 0) {
            return .{ .mean = 0.0, .stddev = 0.0, .recorded_buckets = 0, .weighted_sum = 0 };
        }
        var sum: f64 = 0.0;
        var recorded_buckets: u64 = 0;
        var weighted_sum: u64 = 0;
        var b: u32 = 0;
        while (b < self.bucket_count) : (b += 1) {
            var sb: u32 = if (b == 0) 0 else self.sub_bucket_half_count;
            while (sb < self.sub_bucket_count) : (sb += 1) {
                const idx = self.countsArrayIndex(b, sb);
                if (idx >= self.counts.len) break;
                const c = self.counts[idx];
                if (c > 0) {
                    recorded_buckets += 1;
                    const med = self.medianEquivalentValue(self.valueFromIndex(b, sb));
                    sum += @as(f64, @floatFromInt(med)) * @as(f64, @floatFromInt(c));
                    weighted_sum +%= med *% c;
                }
            }
        }
        const mean = sum / @as(f64, @floatFromInt(self.total_count));
        var sq_diff_sum: f64 = 0.0;
        b = 0;
        while (b < self.bucket_count) : (b += 1) {
            var sb: u32 = if (b == 0) 0 else self.sub_bucket_half_count;
            while (sb < self.sub_bucket_count) : (sb += 1) {
                const idx = self.countsArrayIndex(b, sb);
                if (idx >= self.counts.len) break;
                const c = self.counts[idx];
                if (c > 0) {
                    const med: f64 = @floatFromInt(self.medianEquivalentValue(self.valueFromIndex(b, sb)));
                    const d = med - mean;
                    sq_diff_sum += d * d * @as(f64, @floatFromInt(c));
                }
            }
        }
        const stddev = @sqrt(sq_diff_sum / @as(f64, @floatFromInt(self.total_count)));
        return .{
            .mean = mean,
            .stddev = stddev,
            .recorded_buckets = recorded_buckets,
            .weighted_sum = weighted_sum,
        };
    }
};
