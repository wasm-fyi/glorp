module tdigest;

import ldc.intrinsics : llvm_sqrt, llvm_fabs;

extern(C) @nogc nothrow:

enum uint MAX_CENTROIDS = 256;
enum uint MAX_UNSORTED = 256;
enum uint MERGE_BUF_CAP = MAX_CENTROIDS + MAX_UNSORTED;
enum double PI = 3.14159265358979323846;
enum double HALF_PI = 1.57079632679489661923;
enum double TWO_PI = 6.28318530717958647692;

struct Centroid {
    double mean;
    double weight;
}

// Pure IEEE-754 asin(x) for x in [-1, 1] using identity asin(x) = pi/2 - asin(sqrt(1-x^2)) when |x| > 0.5
double fastAsin(double x) {
    if (x >= 1.0) return HALF_PI;
    if (x <= -1.0) return -HALF_PI;
    bool neg = x < 0.0;
    double ax = neg ? -x : x;

    bool high = ax > 0.5;
    double z = high ? (0.5 * (1.0 - ax)) : (ax * ax);
    double r = high ? llvm_sqrt(z) : ax;

    // Degree-9 minimax-style polynomial approximation for asin(t)/t on [0, 0.5]
    double p = (((((0.0308918810 * z + 0.0170881256) * z + 0.0308918810) * z +
                  0.0446428571) * z + 0.0750000000) * z + 0.1666666667) * z + 1.0;
    // More accurate Taylor on [0, 0.5] with 8 terms:
    // 1 + z/6 + 3z^2/40 + 5z^3/112 + 35z^4/1152 + 63z^5/2816 + 231z^6/13312 + 143z^7/10240
    p = (((((((0.01396484375 * z + 0.01735276442) * z + 0.02237215909) * z +
             0.03038194444) * z + 0.04464285714) * z + 0.07500000000) * z +
           0.16666666667) * z + 1.0);
    double res = r * p;
    if (high) {
        res = HALF_PI - 2.0 * res;
    }
    return neg ? -res : res;
}

double scaleK1(double q, double delta) {
    if (q <= 0.0) return -0.25 * delta;
    if (q >= 1.0) return 0.25 * delta;
    return (delta / TWO_PI) * fastAsin(2.0 * q - 1.0);
}

private void sortCentroids(Centroid* arr, uint n) {
    if (n <= 1) return;
    // Iterative quicksort with insertion sort cutoff (zero recursion stack growth)
    uint[64] loStack;
    uint[64] hiStack;
    int top = 0;
    loStack[0] = 0;
    hiStack[0] = n - 1;

    while (top >= 0) {
        uint lo = loStack[top];
        uint hi = hiStack[top];
        top--;

        if (hi - lo <= 16) {
            for (uint i = lo + 1; i <= hi; i++) {
                Centroid key = arr[i];
                int j = cast(int)i - 1;
                while (j >= cast(int)lo && arr[j].mean > key.mean) {
                    arr[j + 1] = arr[j];
                    j--;
                }
                arr[j + 1] = key;
            }
            continue;
        }

        uint mid = lo + ((hi - lo) >> 1);
        if (arr[mid].mean < arr[lo].mean) {
            Centroid t = arr[lo]; arr[lo] = arr[mid]; arr[mid] = t;
        }
        if (arr[hi].mean < arr[lo].mean) {
            Centroid t = arr[lo]; arr[lo] = arr[hi]; arr[hi] = t;
        }
        if (arr[mid].mean < arr[hi].mean) {
            Centroid t = arr[mid]; arr[mid] = arr[hi]; arr[hi] = t;
        }
        double pivot = arr[hi].mean;
        uint i = lo;
        for (uint j = lo; j < hi; j++) {
            if (arr[j].mean <= pivot) {
                Centroid t = arr[i]; arr[i] = arr[j]; arr[j] = t;
                i++;
            }
        }
        Centroid t = arr[i]; arr[i] = arr[hi]; arr[hi] = t;

        if (i > lo + 1) {
            top++;
            loStack[top] = lo;
            hiStack[top] = i - 1;
        }
        if (i + 1 < hi) {
            top++;
            loStack[top] = i + 1;
            hiStack[top] = hi;
        }
    }
}

struct TDigest {
@nogc nothrow:
    double compression;
    double totalWeight;
    double unmergedWeight;
    double minVal;
    double maxVal;
    uint count;
    uint unmergedCount;
    uint mergeIter;
    Centroid[MAX_CENTROIDS] centroids;
    Centroid[MAX_UNSORTED] unmerged;
    Centroid[MERGE_BUF_CAP] work;

    void reset(double comp) {
        compression = comp;
        totalWeight = 0.0;
        unmergedWeight = 0.0;
        minVal = 1.0e300;
        maxVal = -1.0e300;
        count = 0;
        unmergedCount = 0;
        mergeIter = 0;
    }

    void add(double x, double w = 1.0) {
        if (w <= 0.0) return;
        if (x != x) return; // ignore NaN
        if (x < minVal) minVal = x;
        if (x > maxVal) maxVal = x;
        unmerged[unmergedCount] = Centroid(x, w);
        unmergedCount++;
        unmergedWeight += w;
        if (unmergedCount >= MAX_UNSORTED) {
            compress();
        }
    }

    void compress() {
        if (unmergedCount == 0 && count <= 1) return;

        uint total = 0;
        for (uint i = 0; i < count; i++) {
            work[total++] = centroids[i];
        }
        for (uint i = 0; i < unmergedCount; i++) {
            work[total++] = unmerged[i];
        }
        unmergedCount = 0;

        totalWeight += unmergedWeight;
        unmergedWeight = 0.0;

        if (total == 0) {
            count = 0;
            return;
        }

        sortCentroids(work.ptr, total);

        // Alternate forward and backward passes to avoid asymmetric bias
        bool reversePass = (mergeIter & 1) != 0;
        mergeIter++;

        if (reversePass) {
            for (uint l = 0, r = total - 1; l < r; l++, r--) {
                Centroid tmp = work[l];
                work[l] = work[r];
                work[r] = tmp;
            }
        }

        double n = totalWeight;
        double q0 = 0.0;
        double k0 = scaleK1(0.0, compression);
        double wSoFar = 0.0;

        uint outCount = 0;
        Centroid cur = work[0];
        wSoFar = cur.weight;

        for (uint i = 1; i < total; i++) {
            Centroid next = work[i];
            double proposedWeight = cur.weight + next.weight;
            double q1 = (wSoFar + next.weight) / n;
            // On reverse pass, k1 symmetry k1(1-q) = -k1(q) holds identically
            double k1 = scaleK1(q1, compression);

            bool sameMean = (cur.mean == next.mean);
            if (sameMean || (k1 - k0 <= 1.0 && outCount + (total - i) > 1)) {
                double newMean = cur.mean + (next.mean - cur.mean) * (next.weight / proposedWeight);
                cur.mean = newMean;
                cur.weight = proposedWeight;
            } else {
                centroids[outCount++] = cur;
                q0 = wSoFar / n;
                k0 = scaleK1(q0, compression);
                cur = next;
            }
            wSoFar += next.weight;
        }
        centroids[outCount++] = cur;

        if (reversePass) {
            for (uint l = 0, r = outCount - 1; l < r; l++, r--) {
                Centroid tmp = centroids[l];
                centroids[l] = centroids[r];
                centroids[r] = tmp;
            }
        }

        count = outCount;
    }

    void mergeFrom(ref TDigest other) {
        other.compress();
        if (other.count == 0) return;

        if (other.minVal < minVal) minVal = other.minVal;
        if (other.maxVal > maxVal) maxVal = other.maxVal;

        for (uint i = 0; i < other.count; i++) {
            unmerged[unmergedCount++] = other.centroids[i];
            unmergedWeight += other.centroids[i].weight;
            if (unmergedCount >= MAX_UNSORTED) {
                compress();
            }
        }
        compress();
    }

    double quantile(double q) {
        compress();
        if (count == 0) return 0.0;
        if (count == 1) return centroids[0].mean;
        if (q <= 0.0) return minVal;
        if (q >= 1.0) return maxVal;

        double idx = q * totalWeight;
        if (idx < centroids[0].weight * 0.5) {
            if (centroids[0].weight == 1.0) return minVal;
            double frac = idx / (centroids[0].weight * 0.5);
            return minVal + (centroids[0].mean - minVal) * frac;
        }

        double weightSoFar = centroids[0].weight * 0.5;
        for (uint i = 0; i + 1 < count; i++) {
            double dw = (centroids[i].weight + centroids[i + 1].weight) * 0.5;
            if (weightSoFar + dw > idx) {
                double z1 = idx - weightSoFar;
                double z2 = weightSoFar + dw - idx;
                return (centroids[i].mean * z2 + centroids[i + 1].mean * z1) / dw;
            }
            weightSoFar += dw;
        }

        double tailW = centroids[count - 1].weight * 0.5;
        if (tailW <= 0.0) return maxVal;
        double rem = idx - weightSoFar;
        double frac = rem / tailW;
        if (frac > 1.0) frac = 1.0;
        return centroids[count - 1].mean + (maxVal - centroids[count - 1].mean) * frac;
    }

    double cdf(double x) {
        compress();
        if (count == 0) return 0.0;
        if (x < minVal) return 0.0;
        if (x >= maxVal) return 1.0;
        if (count == 1) {
            double span = maxVal - minVal;
            if (span <= 0.0) return 0.5;
            return (x - minVal) / span;
        }

        if (x < centroids[0].mean) {
            double span = centroids[0].mean - minVal;
            if (span <= 0.0) return (centroids[0].weight * 0.5) / totalWeight;
            return ((x - minVal) / span) * (centroids[0].weight * 0.5) / totalWeight;
        }

        double weightSoFar = centroids[0].weight * 0.5;
        for (uint i = 0; i + 1 < count; i++) {
            if (x < centroids[i + 1].mean) {
                double dw = (centroids[i].weight + centroids[i + 1].weight) * 0.5;
                double span = centroids[i + 1].mean - centroids[i].mean;
                double frac = (span > 0.0) ? ((x - centroids[i].mean) / span) : 0.5;
                return (weightSoFar + dw * frac) / totalWeight;
            }
            weightSoFar += (centroids[i].weight + centroids[i + 1].weight) * 0.5;
        }

        double tailSpan = maxVal - centroids[count - 1].mean;
        double tailW = centroids[count - 1].weight * 0.5;
        double frac = (tailSpan > 0.0) ? ((x - centroids[count - 1].mean) / tailSpan) : 1.0;
        return (weightSoFar + tailW * frac) / totalWeight;
    }
}
