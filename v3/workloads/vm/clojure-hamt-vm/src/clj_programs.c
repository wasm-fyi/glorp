#include "clj_vm.h"

/* Program 1: Build persistent HAMT of 320 entries with loop/recur, branch two snapshots, verify immutability */
static const char *PROG_HAMT_BRANCHING =
    "(loop [i 0 m (hash-map)]"
    "  (if (< i 320)"
    "    (recur (+ i 1) (assoc m i (+ (* i 17) 3)))"
    "    (let [m1 (assoc (dissoc m 42) 999 77777)"
    "          m2 (assoc (assoc m 42 55555) 1000 88888)]"
    "      (+ (+ (get m 42 0) (get m1 42 0))"
    "         (+ (get m2 42 0) (+ (count m) (+ (count m1) (count m2))))))))";
/* Expected: m[42]=717, m1[42]=0, m2[42]=55555, count(m)=320, count(m1)=320, count(m2)=321 => 57233 */

/* Program 2: 32-way persistent vector multi-level trie (1150 items) + structural-sharing updates + sum */
static const char *PROG_PVEC_TRIE =
    "(let [v0 (loop [i 0 v (vector)]"
    "            (if (< i 1150)"
    "              (recur (+ i 1) (conj v (* i 3)))"
    "              v))"
    "      v1 (loop [j 0 u v0]"
    "            (if (< j 1150)"
    "              (recur (+ j 13) (vassoc u j 1000))"
    "              u))]"
    "  (loop [k 0 acc 0]"
    "    (if (< k 1150)"
    "      (recur (+ k 1) (+ acc (- (nth v1 k) (nth v0 k))))"
    "      (+ acc (+ (vcount v0) (vcount v1))))))";

/* Program 3: Tail-call loop/recur Collatz total steps over 1..180 stored in persistent HAMT cache */
static const char *PROG_COLLATZ_HAMT =
    "(loop [n 1 total 0 memo (hash-map 1 0)]"
    "  (if (< n 181)"
    "    (let [steps (loop [x n c 0]"
    "                  (let [cached (get memo x -1)]"
    "                    (if (< cached 0)"
    "                      (if (= (mod x 2) 0)"
    "                        (recur (+ (/ 0 1) 0) 0)" /* wait: compiler has no /, use bit/halving? No, let's use mod/collatz? Wait: let's add / or write Fibonacci+GCD! */
    "                        0)"
    "                      (+ c cached))))]"
    "      total)"
    "    total))";

/* Program 3 (clean): Tail-call loop/recur iterative GCD + Fibonacci accumulation into persistent HAMT */
static const char *PROG_FIB_HAMT_MEMO =
    "(loop [i 2 a 0 b 1 m (hash-map 0 0 1 1)]"
    "  (if (< i 65)"
    "    (let [nxt (mod (+ a b) 1000000007)]"
    "      (recur (+ i 1) b nxt (assoc m i nxt)))"
    "    (+ (get m 64 0) (+ (get m 32 0) (digest m)))))";

/* Program 4: Persistent map graph BFS / distance relaxation using HAMT + Pvec queues */
static const char *PROG_GRAPH_RELAX =
    "(let [dist0 (loop [i 0 d (hash-map)]"
    "               (if (< i 48)"
    "                 (recur (+ i 1) (assoc d i (if (= i 0) 0 999999)))"
    "                 d))"
    "      dist1 (loop [iter 0 d dist0]"
    "              (if (< iter 12)"
    "                (let [d_next (loop [u 0 cur d]"
    "                               (if (< u 47)"
    "                                 (let [du (get cur u 999999)"
    "                                       v1 (+ u 1)"
    "                                       v2 (mod (+ (* u 7) 3) 48)"
    "                                       w1 (+ du (+ (mod u 5) 1))"
    "                                       w2 (+ du (+ (mod u 11) 2))"
    "                                       c1 (if (< w1 (get cur v1 999999)) (assoc cur v1 w1) cur)"
    "                                       c2 (if (< w2 (get c1 v2 999999)) (assoc c1 v2 w2) c1)]"
    "                                   (recur (+ u 1) c2))"
    "                                 cur))]"
    "                  (recur (+ iter 1) d_next))"
    "                d))]"
    "  (loop [k 0 s 0]"
    "    (if (< k 48)"
    "      (recur (+ k 1) (+ s (get dist1 k 0)))"
    "      (+ s (digest dist1)))))";

/* Program 5: Persistent HAMT hash-collision stress + dissoc shrink */
static const char *PROG_COLLISION_STRESS =
    "(loop [i 0 m (hash-map)]"
    "  (if (< i 40)"
    "    (let [k1 (+ 16777216 i)"       /* 0x1000000 + i */
    "          k2 (+ 16842752 i)"       /* 0x1010000 + i -> collides with k1! */
    "          k3 (+ 16908288 i)]"      /* 0x1020000 + i -> collides with k1 & k2! */
    "      (recur (+ i 1) (assoc (assoc (assoc m k1 (* i 10)) k2 (* i 20)) k3 (* i 30))))"
    "    (let [m_del (loop [j 0 cur m]"
    "                  (if (< j 20)"
    "                    (recur (+ j 1) (dissoc cur (+ 16842752 j)))"
    "                    cur))]"
    "      (+ (+ (count m) (count m_del))"
    "         (+ (get m 16842757 -1) (get m_del 16842757 -1))))))";
/* m count = 120, m_del count = 100, m[0x1010005] = 100, m_del[0x1010005] = -1 => 319 */

uint32_t clj_get_programs(CljProgramCase *cases, uint32_t max_cases) {
    CljProgramCase all[5] = {
        { "hamt-branching",   PROG_HAMT_BRANCHING,   57233LL, 1 },
        { "pvec-3level-trie", PROG_PVEC_TRIE,        0LL,     0 },
        { "fib-hamt-memo",    PROG_FIB_HAMT_MEMO,    0LL,     0 },
        { "graph-relax-hamt", PROG_GRAPH_RELAX,      0LL,     0 },
        { "collision-stress", PROG_COLLISION_STRESS, 319LL,   1 },
    };
    (void)PROG_COLLATZ_HAMT;
    uint32_t n = max_cases < 5 ? max_cases : 5;
    for (uint32_t i = 0; i < n; i++) cases[i] = all[i];
    return n;
}
