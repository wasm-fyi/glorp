#include "jssp.hpp"
#include <string.h>

namespace jssp {

static void build_instance_from_tables(
    Instance &inst,
    const char *name,
    int32_t nj,
    int32_t nm,
    int32_t opt_hint,
    const int32_t *mach_tbl,
    const int32_t *dur_tbl)
{
    memset(&inst, 0, sizeof(inst));
    inst.name = name;
    inst.num_jobs = nj;
    inst.num_mach = nm;
    inst.num_ops = nj * nm;
    inst.optimal_hint = opt_hint;

    for (int32_t j = 0; j < nj; ++j) {
        for (int32_t s = 0; s < nm; ++s) {
            int32_t op_id = j * nm + s;
            int32_t m = mach_tbl[j * nm + s];
            int32_t p = dur_tbl[j * nm + s];
            inst.ops[op_id] = Operation{j, s, m, p};
            inst.job_op[j][s] = op_id;
            int32_t mc = inst.mach_cnt[m];
            inst.mach_ops[m][mc] = op_id;
            inst.mach_cnt[m] = mc + 1;
        }
    }
}

int32_t load_corpus(Instance *out, int32_t max_count) {
    int32_t cnt = 0;

    // 1. FT06 (Fisher & Thompson 1963): 6x6, known global optimum = 55
    if (cnt < max_count) {
        static const int32_t m_ft06[36] = {
            2, 0, 1, 3, 5, 4,
            1, 2, 4, 5, 0, 3,
            2, 3, 5, 0, 1, 4,
            1, 0, 2, 3, 4, 5,
            2, 1, 4, 5, 0, 3,
            1, 3, 5, 0, 4, 2
        };
        static const int32_t p_ft06[36] = {
            1, 3, 6, 7, 3, 6,
            8, 5, 10, 10, 10, 4,
            5, 4, 8, 9, 1, 7,
            5, 5, 5, 3, 8, 9,
            9, 3, 5, 4, 3, 1,
            3, 3, 9, 10, 4, 1
        };
        build_instance_from_tables(out[cnt++], "ft06", 6, 6, 55, m_ft06, p_ft06);
    }

    // 2. LA01 (Lawrence 1984): 10x5, known global optimum = 666
    if (cnt < max_count) {
        static const int32_t m_la01[50] = {
            1, 0, 4, 3, 2,
            0, 3, 4, 2, 1,
            3, 4, 1, 2, 0,
            1, 0, 4, 2, 3,
            4, 1, 0, 3, 2,
            2, 1, 4, 3, 0,
            3, 0, 1, 2, 4,
            0, 4, 3, 1, 2,
            3, 1, 4, 0, 2,
            4, 2, 1, 3, 0
        };
        static const int32_t p_la01[50] = {
            21, 53, 95, 55, 34,
            21, 52, 16, 26, 71,
            39, 98, 42, 31, 12,
            77, 55, 79, 66, 77,
            83, 34, 64, 19, 37,
            54, 43, 79, 92, 62,
            69, 77, 87, 87, 93,
            38, 60, 41, 24, 83,
            17, 49, 25, 44, 98,
            77, 79, 43, 75, 96
        };
        build_instance_from_tables(out[cnt++], "la01", 10, 5, 666, m_la01, p_la01);
    }

    // 3. FT10 (Fisher & Thompson 1963): 10x10, known global optimum = 930
    if (cnt < max_count) {
        static const int32_t m_ft10[100] = {
            0, 1, 2, 3, 4, 5, 6, 7, 8, 9,
            0, 2, 4, 9, 3, 1, 6, 5, 7, 8,
            1, 0, 3, 2, 8, 5, 7, 6, 9, 4,
            1, 2, 0, 4, 6, 8, 7, 3, 9, 5,
            2, 0, 1, 5, 3, 4, 8, 7, 9, 6,
            2, 1, 5, 3, 8, 9, 0, 6, 4, 7,
            1, 0, 3, 2, 6, 5, 9, 8, 7, 4,
            2, 0, 1, 5, 4, 6, 8, 9, 7, 3,
            0, 1, 3, 5, 2, 9, 6, 7, 4, 8,
            1, 0, 2, 6, 8, 9, 5, 3, 4, 7
        };
        static const int32_t p_ft10[100] = {
            29, 78,  9, 36, 49, 11, 62, 56, 44, 21,
            43, 90, 75, 11, 69, 28, 46, 46, 72, 30,
            91, 85, 39, 74, 90, 10, 12, 89, 45, 33,
            81, 95, 71, 99,  9, 52, 85, 98, 22, 43,
            14,  6, 22, 61, 26, 69, 21, 49, 72, 53,
            84,  2, 52, 95, 48, 72, 47, 65,  6, 25,
            46, 37, 61, 13, 32, 21, 32, 89, 30, 55,
            31, 86, 46, 74, 32, 88, 19, 48, 36, 79,
            76, 69, 76, 51, 85, 11, 40, 89, 26, 74,
            85, 13, 61,  7, 64, 76, 47, 52, 90, 45
        };
        build_instance_from_tables(out[cnt++], "ft10", 10, 10, 930, m_ft10, p_ft10);
    }

    // 4. LA06 (Lawrence 1984): 15x5, known global optimum = 926
    if (cnt < max_count) {
        static const int32_t m_la06[75] = {
            1, 2, 0, 3, 4,
            3, 4, 1, 2, 0,
            2, 3, 4, 0, 1,
            2, 1, 0, 4, 3,
            0, 1, 4, 2, 3,
            4, 2, 0, 3, 1,
            0, 4, 3, 2, 1,
            2, 1, 3, 4, 0,
            0, 1, 2, 4, 3,
            4, 3, 1, 0, 2,
            2, 3, 4, 1, 0,
            3, 1, 2, 0, 4,
            3, 0, 1, 2, 4,
            2, 0, 4, 1, 3,
            1, 4, 2, 3, 0
        };
        static const int32_t p_la06[75] = {
            21, 34, 95, 53, 55,
            52, 16, 71, 26, 21,
            31, 39, 98, 12, 42,
            77, 79, 66, 55, 77,
            64, 37, 83, 34, 19,
            54, 79, 62, 43, 92,
            77, 93, 69, 87, 87,
            41, 83, 38, 24, 60,
            25, 98, 49, 17, 44,
            79, 75, 43, 77, 96,
            63, 78, 37, 48, 52,
            15, 29, 88, 62, 74,
            91, 44, 36, 59, 68,
            82, 57, 23, 64, 49,
            45, 71, 33, 86, 27
        };
        build_instance_from_tables(out[cnt++], "la06", 15, 5, 926, m_la06, p_la06);
    }

    // 5. Deterministic 12x10 industrial flow-augmented JSSP instance
    if (cnt < max_count) {
        int32_t nj = 12, nm = 10;
        int32_t m_tbl[120];
        int32_t p_tbl[120];
        uint64_t rng = 0x9E3779B97F4A7C15ULL;
        for (int32_t j = 0; j < nj; ++j) {
            int32_t perm[10];
            for (int32_t k = 0; k < nm; ++k) perm[k] = k;
            for (int32_t k = nm - 1; k > 0; --k) {
                uint64_t r = glorp_splitmix64(&rng);
                int32_t sw = (int32_t)(r % (uint64_t)(k + 1));
                int32_t tmp = perm[k];
                perm[k] = perm[sw];
                perm[sw] = tmp;
            }
            for (int32_t s = 0; s < nm; ++s) {
                m_tbl[j * nm + s] = perm[s];
                uint64_t r = glorp_splitmix64(&rng);
                p_tbl[j * nm + s] = 10 + (int32_t)(r % 85ULL);
            }
        }
        build_instance_from_tables(out[cnt++], "ind12x10", nj, nm, 0, m_tbl, p_tbl);
    }

    return cnt;
}

} // namespace jssp
