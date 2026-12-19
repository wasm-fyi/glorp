module vec3;

extern (C) @nogc nothrow {
    double sqrt(double x);
    double sin(double x);
    double cos(double x);
    double atan2(double y, double x);
}

struct Vec3 {
    double x;
    double y;
    double z;

    @nogc nothrow const:
    Vec3 opBinary(string op)(Vec3 rhs) {
        static if (op == "+") return Vec3(x + rhs.x, y + rhs.y, z + rhs.z);
        else static if (op == "-") return Vec3(x - rhs.x, y - rhs.y, z - rhs.z);
    }

    Vec3 scale(double s) {
        return Vec3(x * s, y * s, z * s);
    }

    double dot(Vec3 rhs) {
        return x * rhs.x + y * rhs.y + z * rhs.z;
    }

    Vec3 cross(Vec3 rhs) {
        return Vec3(
            y * rhs.z - z * rhs.y,
            z * rhs.x - x * rhs.z,
            x * rhs.y - y * rhs.x
        );
    }

    double normSq() {
        return x * x + y * y + z * z;
    }

    double norm() {
        return sqrt(normSq());
    }

    Vec3 normalized() {
        double n = norm();
        if (n < 1e-12) return Vec3(1.0, 0.0, 0.0);
        double inv = 1.0 / n;
        return Vec3(x * inv, y * inv, z * inv);
    }
}

@nogc nothrow:

double dist(Vec3 a, Vec3 b) {
    return (a - b).norm();
}

/// Natural Extension Reference Frame (NeRF): place atom D given A, B, C,
/// bond length |C-D|, bond angle theta (B-C-D), and dihedral torsion phi (A-B-C-D).
Vec3 nerfPlace(Vec3 a, Vec3 b, Vec3 c, double bondLen, double thetaRad, double torsionRad) {
    Vec3 bc = (c - b).normalized();
    Vec3 ab = b - a;
    Vec3 n = ab.cross(bc).normalized();
    Vec3 m = n.cross(bc);

    double sinT = sin(thetaRad);
    double cosT = cos(thetaRad);
    double cosP = cos(torsionRad);
    double sinP = sin(torsionRad);

    // Local coordinates: -bc*cos(theta) + m*sin(theta)*cos(phi) + n*sin(theta)*sin(phi)
    double dx = -cosT * bondLen;
    double dy = sinT * cosP * bondLen;
    double dz = sinT * sinP * bondLen;

    return c + bc.scale(dx) + m.scale(dy) + n.scale(dz);
}

/// Signed dihedral angle A-B-C-D in radians [-pi, pi].
double dihedralAngle(Vec3 a, Vec3 b, Vec3 c, Vec3 d) {
    Vec3 b0 = a - b;
    Vec3 b1 = c - b;
    Vec3 b2 = d - c;

    Vec3 b1n = b1.normalized();
    Vec3 v = b0 - b1n.scale(b0.dot(b1n));
    Vec3 w = b2 - b1n.scale(b2.dot(b1n));
    double x = v.dot(w);
    double y = b1n.cross(v).dot(w);
    return atan2(y, x);
}
