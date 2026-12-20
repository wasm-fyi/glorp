module linear_model;

struct LinearModel {
    double a = 0.0;
    double b = 0.0;
    long pivot = 0;

    int predict(long key, int max_pos) const {
        double p = a * cast(double)(key - pivot) + b;
        if (p <= 0.0) return 0;
        if (p >= cast(double)max_pos) return max_pos;
        return cast(int)p;
    }

    double predict_double(long key) const {
        return a * cast(double)(key - pivot) + b;
    }

    void expand(double factor) {
        a *= factor;
        b *= factor;
    }
}

struct LinearModelBuilder {
    int count = 0;
    long origin = 0;
    double x_sum = 0.0;
    double y_sum = 0.0;
    double xx_sum = 0.0;
    double xy_sum = 0.0;
    long x_min = long.max;
    long x_max = long.min;
    double y_min = 1e30;
    double y_max = -1e30;

    void reset() {
        count = 0;
        origin = 0;
        x_sum = 0.0;
        y_sum = 0.0;
        xx_sum = 0.0;
        xy_sum = 0.0;
        x_min = long.max;
        x_max = long.min;
        y_min = 1e30;
        y_max = -1e30;
    }

    void add(long x, double y) {
        if (count == 0) origin = x;
        double dx = cast(double)(x - origin);
        count++;
        x_sum += dx;
        y_sum += y;
        xx_sum += dx * dx;
        xy_sum += dx * y;
        if (x < x_min) x_min = x;
        if (x > x_max) x_max = x;
        if (y < y_min) y_min = y;
        if (y > y_max) y_max = y;
    }

    LinearModel build() const {
        LinearModel m;
        m.pivot = origin;
        if (count <= 1 || x_min == x_max) {
            m.a = 0.0;
            m.b = count > 0 ? (y_sum / cast(double)count) : 0.0;
            return m;
        }
        double n = cast(double)count;
        double mean_x = x_sum / n;
        double mean_y = y_sum / n;
        double var_x = xx_sum - x_sum * mean_x;
        double cov_xy = xy_sum - x_sum * mean_y;
        if (var_x <= 1e-12 && var_x >= -1e-12) {
            m.a = 0.0;
            m.b = mean_y;
        } else {
            m.a = cov_xy / var_x;
            m.b = mean_y - m.a * mean_x;
        }
        if (m.a < 0.0) {
            m.a = (y_max - y_min) / cast(double)(x_max - x_min);
            m.b = y_min - m.a * cast(double)(x_min - origin);
        }
        return m;
    }
}
