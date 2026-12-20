module types;

extern (C) @nogc nothrow:

enum size_t MAX_N = 96;
enum size_t MAX_MAT = MAX_N * MAX_N;

struct RefineWorkspace {
    double[MAX_MAT] a64 = 0.0;
    float[MAX_MAT] lu32 = 0.0f;
    int[MAX_N] piv = 0;

    double[MAX_N] x_true = 0.0;
    double[MAX_N] b64 = 0.0;
    double[MAX_N] x64 = 0.0;
    double[MAX_N] res64 = 0.0;
    float[MAX_N] rhs32 = 0.0f;
    float[MAX_N] corr32 = 0.0f;
}

__gshared RefineWorkspace gWork;

double glorp_fabs(double x) {
    return x < 0.0 ? -x : x;
}

float glorp_fabsf(float x) {
    return x < 0.0f ? -x : x;
}

double glorp_sqrt(double x);
double glorp_sin(double x);
double glorp_cos(double x);

ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

double randUnit(ulong* state) {
    ulong bits = splitmix64(state) >> 11;
    return cast(double)bits * (1.0 / cast(double)(1UL << 53));
}
