package main

var topicTerms = [8][10]string{
	{"btree", "wal", "checkpoint", "transaction", "mvcc", "snapshot", "index", "buffer", "tuple", "vacuum"},
	{"ssa", "dominator", "regalloc", "bytecode", "ast", "parser", "inline", "codegen", "liveness", "peephole"},
	{"packet", "tcp", "quic", "congestion", "socket", "routing", "tls", "latency", "multiplex", "handshake"},
	{"aes", "gcm", "blake3", "curve25519", "chacha20", "merkle", "signature", "nonce", "digest", "cipher"},
	{"raft", "quorum", "consensus", "leader", "election", "gossip", "shard", "replica", "heartbeat", "epoch"},
	{"shader", "raster", "bvh", "raytrace", "mipmap", "texture", "vertex", "frustum", "specular", "mesh"},
	{"rank", "select", "wavelet", "suffix", "trie", "treap", "symspell", "tfidf", "cosine", "sparse"},
	{"kernel", "scheduler", "syscall", "paging", "mutex", "futex", "interrupt", "slab", "epoll", "cgroup"},
}

var bridgeTerms = [8]string{
	"memory", "cache", "throughput", "benchmark", "latency", "pipeline", "vector", "compact",
}

func appendStr(dst []byte, pos int, s string) int {
	for i := 0; i < len(s) && pos < len(dst); i++ {
		dst[pos] = s[i]
		pos++
	}
	return pos
}

func generateCorpusDoc(docIdx int, rng *uint64, buf *[512]byte) int {
	pos := 0
	primary := docIdx & 7
	secondary := (docIdx*3 + 1) & 7

	numWords := 18 + (docIdx % 13)
	for w := 0; w < numWords; w++ {
		if w > 0 && pos < len(buf) {
			buf[pos] = ' '
			pos++
		}
		r := splitmix64(rng)
		sel := r & 15
		if sel < 9 {
			pos = appendStr(buf[:], pos, topicTerms[primary][int((r>>4)%10)])
		} else if sel < 13 {
			pos = appendStr(buf[:], pos, topicTerms[secondary][int((r>>4)%10)])
		} else {
			pos = appendStr(buf[:], pos, bridgeTerms[int((r>>4)%8)])
		}
	}
	return pos
}

func generateQuery(qIdx int, rng *uint64, buf *[256]byte) int {
	pos := 0
	primary := qIdx & 7
	secondary := (qIdx + 3) & 7
	nTerms := 2 + (qIdx % 4)
	for w := 0; w < nTerms; w++ {
		if w > 0 && pos < len(buf) {
			buf[pos] = ' '
			pos++
		}
		r := splitmix64(rng)
		if w == 0 || (r&3) != 0 {
			pos = appendStr(buf[:], pos, topicTerms[primary][int((r>>4)%10)])
		} else {
			pos = appendStr(buf[:], pos, topicTerms[secondary][int((r>>4)%10)])
		}
	}
	if qIdx%19 == 0 {
		pos = appendStr(buf[:], pos, " unknowntermxyz")
	}
	return pos
}
