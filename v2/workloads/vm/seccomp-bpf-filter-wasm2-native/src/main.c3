module main;
import bpf;
import verifier;
import corpus;

fn ulong fnv64(ulong h, ulong v) @inline
{
	return (h ^ v) * 1099511628211;
}

fn ulong benchmark() @export("benchmark")
{
	ulong chk = 14695981039346656037;
	bpf::SockFilter[64] prog1;
	bpf::SockFilter[64] prog2;
	bpf::SockFilter[16] bad;

	int len1 = corpus::build_oci_filter(&prog1[0]);
	int len2 = corpus::build_net_filter(&prog2[0]);
	if (!verifier::bpf_verify(&prog1[0], len1)) return 0xDEAD000500000001;
	if (!verifier::bpf_verify(&prog2[0], len2)) return 0xDEAD000500000002;

	for (int b = 0; b < 4; b++)
	{
		int blen = corpus::build_bad_filter(b, &bad[0]);
		if (verifier::bpf_verify(&bad[0], blen)) return 0xDEAD000500000010 + (ulong)b;
		chk = fnv64(chk, (ulong)(b + 100));
	}

	uint[12] syscalls = {
		corpus::SYS_READ, corpus::SYS_WRITE, corpus::SYS_CLOSE,
		corpus::SYS_MMAP, corpus::SYS_SOCKET, corpus::SYS_CLONE,
		corpus::SYS_PTRACE, corpus::SYS_MOUNT, corpus::SYS_FUTEX,
		corpus::SYS_EXITG, 0x40000001, 999
	};

	ulong steps = 0;
	for (uint i = 0; i < 128; i++)
	{
		bpf::SeccompData pkt;
		pkt.nr = syscalls[i % 12];
		pkt.arch = (i % 17 == 0) ? 0x40000003 : corpus::AUDIT_ARCH_X86_64;
		pkt.ip = 0x7fff00001000 + (ulong)i * 16;
		pkt.args[0] = (pkt.nr == corpus::SYS_CLONE && (i & 1) != 0) ? 0x10000000 : 2;
		pkt.args[1] = 1 + (ulong)(i % 4);
		pkt.args[2] = ((i & 3) == 0) ? 0x06 : 0x03; // mmap W^X vs RW
		pkt.args[3] = 0x22;

		uint r1 = bpf::bpf_run(&prog1[0], len1, &pkt, &steps);
		uint r2 = bpf::bpf_run(&prog2[0], len2, &pkt, &steps);
		chk = fnv64(chk, (ulong)r1);
		chk = fnv64(chk, (ulong)r2);
	}
	chk = fnv64(chk, steps);
	return chk;
}
