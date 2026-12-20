module partition;

const int NUM_PARTITIONS = 32;
const int PART_MASK = NUM_PARTITIONS - 1;
const int MAX_R_ROWS = 4096;
const int MAX_S_ROWS = 16384;

struct Tuple
{
	uint key;
	int val;
	uint row_id;
	uint tag;
}

struct PartitionedRel
{
	uint[NUM_PARTITIONS] offsets;
	uint[NUM_PARTITIONS] counts;
	uint total_rows;
}

fn uint hash_key_partition(uint k) @inline
{
	// Murmur3 32-bit finalizer mix; top bits choose partition
	uint h = k ^ 0x9E3779B9;
	h ^= h >> 16;
	h *= 0x85EBCA6B;
	h ^= h >> 13;
	h *= 0xC2B2AE35;
	h ^= h >> 16;
	return (h >> 27) & PART_MASK;
}

fn uint hash_key_probe(uint k) @inline
{
	uint h = k * 0x9E3779B1;
	h ^= h >> 15;
	h *= 0x2C1B3C6D;
	h ^= h >> 12;
	return h;
}

fn void radix_partition(Tuple* src, uint n, Tuple* dst, PartitionedRel* meta)
{
	uint[NUM_PARTITIONS] cursor;
	for (int p = 0; p < NUM_PARTITIONS; p++)
	{
		meta.counts[p] = 0;
	}

	// Pass 1: histogram
	for (uint i = 0; i < n; i++)
	{
		uint p = hash_key_partition(src[i].key);
		meta.counts[p]++;
	}

	// Prefix sum
	uint sum = 0;
	for (int p = 0; p < NUM_PARTITIONS; p++)
	{
		meta.offsets[p] = sum;
		cursor[p] = sum;
		sum += meta.counts[p];
	}
	meta.total_rows = n;

	// Pass 2: scatter into contiguous partition buckets
	for (uint i = 0; i < n; i++)
	{
		uint p = hash_key_partition(src[i].key);
		uint pos = cursor[p]++;
		dst[pos] = src[i];
	}
}
