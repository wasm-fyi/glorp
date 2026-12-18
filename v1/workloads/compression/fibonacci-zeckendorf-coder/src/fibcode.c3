module fibcode;

// Precomputed 46-entry Fibonacci lookup table: F(2)=1, F(3)=2, ..., F(47)=1836311903.
// Supports Zeckendorf representation of all integers in [1, 2971215072].
const uint[46] FIB_LUT = {
    1, 2, 3, 5, 8, 13, 21, 34, 55, 89,
    144, 233, 377, 610, 987, 1597, 2584, 4181, 6765, 10946,
    17711, 28657, 46368, 75025, 121393, 196418, 317811, 514229, 832040, 1346269,
    2178309, 3524578, 5702887, 9227465, 14930352, 24157817, 39088169, 63245986, 102334155, 165580141,
    267914296, 433494437, 701408733, 1134903170, 1836311903, 2971215073
};

struct FibBitWriter
{
    char* buf;
    usz cap;
    usz byte_pos;
    uint bit_acc;
    uint bits_in_acc;
    usz total_bits;
}

fn void FibBitWriter.init(&self, char* buf, usz cap)
{
    self.buf = buf;
    self.cap = cap;
    self.byte_pos = 0;
    self.bit_acc = 0;
    self.bits_in_acc = 0;
    self.total_bits = 0;
}

fn bool FibBitWriter.write_bit(&self, uint bit)
{
    self.bit_acc |= (bit & 1) << self.bits_in_acc;
    self.bits_in_acc += 1;
    self.total_bits += 1;
    if (self.bits_in_acc == 8)
    {
        if (self.byte_pos >= self.cap) return false;
        self.buf[self.byte_pos] = (char)(self.bit_acc & 0xff);
        self.byte_pos += 1;
        self.bit_acc = 0;
        self.bits_in_acc = 0;
    }
    return true;
}

fn bool FibBitWriter.flush(&self)
{
    if (self.bits_in_acc > 0)
    {
        if (self.byte_pos >= self.cap) return false;
        self.buf[self.byte_pos] = (char)(self.bit_acc & 0xff);
        self.byte_pos += 1;
        self.bit_acc = 0;
        self.bits_in_acc = 0;
    }
    return true;
}

struct FibBitReader
{
    char* buf;
    usz total_bits;
    usz bit_pos;
}

fn void FibBitReader.init(&self, char* buf, usz total_bits)
{
    self.buf = buf;
    self.total_bits = total_bits;
    self.bit_pos = 0;
}

fn int FibBitReader.read_bit(&self)
{
    if (self.bit_pos >= self.total_bits) return -1;
    usz byte_idx = self.bit_pos >> 3;
    uint bit_idx = (uint)(self.bit_pos & 7);
    self.bit_pos += 1;
    return (int)(((uint)self.buf[byte_idx] >> bit_idx) & 1);
}

// Encode a positive integer (>= 1) using Fibonacci universal coding:
// reversed Zeckendorf bit-vector followed by a '1' bit creating the '11' sync delimiter.
fn bool fib_encode(FibBitWriter* w, uint value)
{
    if (value == 0) return false;

    // Find highest index k such that FIB_LUT[k] <= value.
    int top = 0;
    while (top + 1 < 46 && FIB_LUT[top + 1] <= value)
    {
        top += 1;
    }

    ulong bits = 0;
    uint rem = value;
    for (int i = top; i >= 0; i--)
    {
        uint f = FIB_LUT[i];
        if (f <= rem)
        {
            rem -= f;
            bits |= 1UL << (uint)i;
            if (i > 0) i -= 1; // Non-adjacent Zeckendorf invariant
        }
    }
    if (rem != 0) return false;

    // Emit reversed bit-vector from F[0]..F[top], then extra '1' for '11' delimiter.
    for (int i = 0; i <= top; i++)
    {
        uint b = (uint)((bits >> (uint)i) & 1UL);
        if (!w.write_bit(b)) return false;
    }
    return w.write_bit(1);
}

// Decode a Fibonacci universal codeword terminated by two consecutive '1' bits.
fn bool fib_decode(FibBitReader* r, uint* out_val)
{
    uint sum = 0;
    uint prev = 0;
    for (int idx = 0; idx < 47; idx++)
    {
        int b = r.read_bit();
        if (b < 0) return false;
        uint cur = (uint)b;
        if (cur == 1 && prev == 1)
        {
            *out_val = sum;
            return true;
        }
        if (cur == 1)
        {
            if (idx >= 46) return false;
            sum += FIB_LUT[idx];
        }
        prev = cur;
    }
    return false;
}

// Self-synchronizing scan: advance until '11' codeword delimiter is observed.
fn bool fib_resync(FibBitReader* r)
{
    uint prev = 0;
    while (true)
    {
        int b = r.read_bit();
        if (b < 0) return false;
        uint cur = (uint)b;
        if (cur == 1 && prev == 1) return true;
        prev = cur;
    }
}
