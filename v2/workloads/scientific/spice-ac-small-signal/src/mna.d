module mna;

import core.simd;
import math_d;

@nogc nothrow:

enum int MAX_UNK = 32;
enum int MAX_ROW_NNZ = 32;

struct SparseEntry {
    int col;
    double2 val;
}

struct SparseRow {
    int len;
    SparseEntry[MAX_ROW_NNZ] entries;
}

struct MNASystem {
    @nogc nothrow:
    int n; // number of unknowns (node voltages + branch currents)
    SparseRow[MAX_UNK] rows;
    double2[MAX_UNK] rhs;
    double2[MAX_UNK] sol;

    void reset(int dim) {
        n = dim;
        for (int i = 0; i < dim; ++i) {
            rows[i].len = 0;
            rhs[i] = cpack(0.0, 0.0);
            sol[i] = cpack(0.0, 0.0);
        }
    }

    void addEntry(int r, int c, double2 v) {
        if (r < 0 || c < 0 || r >= n || c >= n) return;
        SparseRow* row = &rows[r];
        int k = 0;
        while (k < row.len && row.entries[k].col < c) {
            ++k;
        }
        if (k < row.len && row.entries[k].col == c) {
            row.entries[k].val = row.entries[k].val + v;
            return;
        }
        if (row.len >= MAX_ROW_NNZ) return;
        for (int m = row.len; m > k; --m) {
            row.entries[m] = row.entries[m - 1];
        }
        row.entries[k].col = c;
        row.entries[k].val = v;
        row.len++;
    }

    double2 getEntry(int r, int c) const {
        const SparseRow* row = &rows[r];
        int lo = 0;
        int hi = row.len - 1;
        while (lo <= hi) {
            int mid = (lo + hi) >> 1;
            int mc = row.entries[mid].col;
            if (mc == c) return row.entries[mid].val;
            if (mc < c) lo = mid + 1;
            else hi = mid - 1;
        }
        return cpack(0.0, 0.0);
    }

    void stampConductance(int n1, int n2, double2 y) {
        // Nodes are 1-based; 0 is GND
        int r1 = n1 - 1;
        int r2 = n2 - 1;
        if (r1 >= 0) addEntry(r1, r1, y);
        if (r2 >= 0) addEntry(r2, r2, y);
        if (r1 >= 0 && r2 >= 0) {
            double2 negY = cpack(-y[0], -y[1]);
            addEntry(r1, r2, negY);
            addEntry(r2, r1, negY);
        }
    }

    void stampResistor(int n1, int n2, double R) {
        stampConductance(n1, n2, cpack(1.0 / R, 0.0));
    }

    void stampCapacitor(int n1, int n2, double C, double omega) {
        stampConductance(n1, n2, cpack(0.0, omega * C));
    }

    void stampInductor(int n1, int n2, int brIdx, double L, double omega) {
        // Branch equation: V(n1) - V(n2) - j*omega*L * I_L = 0
        int r1 = n1 - 1;
        int r2 = n2 - 1;
        if (r1 >= 0) {
            addEntry(r1, brIdx, cpack(1.0, 0.0));
            addEntry(brIdx, r1, cpack(1.0, 0.0));
        }
        if (r2 >= 0) {
            addEntry(r2, brIdx, cpack(-1.0, 0.0));
            addEntry(brIdx, r2, cpack(-1.0, 0.0));
        }
        addEntry(brIdx, brIdx, cpack(-1e-6, -omega * L));
    }

    void stampMutualInductance(int br1, int br2, double M, double omega) {
        double2 zm = cpack(0.0, -omega * M);
        addEntry(br1, br2, zm);
        addEntry(br2, br1, zm);
    }

    void stampVSourceAC(int nPlus, int nMinus, int brIdx, double magRe, double magIm) {
        int rp = nPlus - 1;
        int rm = nMinus - 1;
        if (rp >= 0) {
            addEntry(rp, brIdx, cpack(1.0, 0.0));
            addEntry(brIdx, rp, cpack(1.0, 0.0));
        }
        if (rm >= 0) {
            addEntry(rm, brIdx, cpack(-1.0, 0.0));
            addEntry(brIdx, rm, cpack(-1.0, 0.0));
        }
        rhs[brIdx] = rhs[brIdx] + cpack(magRe, magIm);
    }

    void stampOpAmpMacromodel(int nInPlus, int nInMinus, int nOut, int brIdx, double a0, double fpHz, double omega) {
        // Single-pole op-amp: Vout - A(jw)*(V+ - V-) = 0, A(jw) = A0 / (1 + j * f / f_p)
        // Rearranged: Vout * (1 + j*w/wp) - A0*(V+ - V-) = 0 -> avoids division by small gains
        double wp = TWO_PI * fpHz;
        double2 pole = cpack(1.0, omega / wp);
        double2 negA0 = cpack(-a0, 0.0);
        double2 posA0 = cpack(a0, 0.0);

        int ro = nOut - 1;
        int rp = nInPlus - 1;
        int rm = nInMinus - 1;

        if (ro >= 0) {
            addEntry(ro, brIdx, cpack(1.0, 0.0));
            addEntry(brIdx, ro, pole);
        }
        if (rp >= 0) addEntry(brIdx, rp, negA0);
        if (rm >= 0) addEntry(brIdx, rm, posA0);
    }

    bool solveSparseLU() {
        // Sparse Gaussian elimination with partial pivoting and fill-in preservation
        for (int k = 0; k < n; ++k) {
            int pivRow = k;
            double bestMag2 = cmag2(getEntry(k, k));
            for (int r = k + 1; r < n; ++r) {
                double m2 = cmag2(getEntry(r, k));
                if (m2 > bestMag2) {
                    bestMag2 = m2;
                    pivRow = r;
                }
            }
            if (bestMag2 < 1e-30) {
                return false;
            }
            if (pivRow != k) {
                SparseRow tmpRow = rows[k];
                rows[k] = rows[pivRow];
                rows[pivRow] = tmpRow;
                double2 tmpRhs = rhs[k];
                rhs[k] = rhs[pivRow];
                rhs[pivRow] = tmpRhs;
            }

            double2 pivVal = getEntry(k, k);
            // Eliminate column k in rows r > k using sparse pivot row entries
            for (int r = k + 1; r < n; ++r) {
                double2 aik = getEntry(r, k);
                if (cmag2(aik) < 1e-36) continue;
                double2 factor = cdiv(aik, pivVal);

                // Subtract factor * rows[k] (for cols > k) from rows[r]
                for (int p = 0; p < rows[k].len; ++p) {
                    int col = rows[k].entries[p].col;
                    if (col <= k) continue;
                    double2 prod = cmul(factor, rows[k].entries[p].val);
                    addEntry(r, col, cpack(-prod[0], -prod[1]));
                }
                rhs[r] = rhs[r] - cmul(factor, rhs[k]);
            }
        }

        // Back substitution
        for (int i = n - 1; i >= 0; --i) {
            double2 sum = rhs[i];
            for (int p = 0; p < rows[i].len; ++p) {
                int col = rows[i].entries[p].col;
                if (col > i) {
                    sum = sum - cmul(rows[i].entries[p].val, sol[col]);
                }
            }
            double2 diag = getEntry(i, i);
            sol[i] = cdiv(sum, diag);
        }
        return true;
    }
}
