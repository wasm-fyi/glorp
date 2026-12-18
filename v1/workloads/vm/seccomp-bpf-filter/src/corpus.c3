module corpus;
import bpf;

const uint AUDIT_ARCH_X86_64 = 0xc000003e;
const uint SYS_READ   = 0;
const uint SYS_WRITE  = 1;
const uint SYS_CLOSE  = 3;
const uint SYS_MMAP   = 9;
const uint SYS_SOCKET = 41;
const uint SYS_CLONE  = 56;
const uint SYS_PTRACE = 101;
const uint SYS_MOUNT  = 165;
const uint SYS_FUTEX  = 202;
const uint SYS_EXITG  = 231;

const uint EPERM  = 1;
const uint EACCES = 13;
const uint ENOSYS = 38;

fn bpf::SockFilter stmt(ushort code, uint k) @inline
{
	return { .code = code, .jt = 0, .jf = 0, .k = k };
}

fn bpf::SockFilter jump(ushort code, uint k, char jt, char jf) @inline
{
	return { .code = code, .jt = jt, .jf = jf, .k = k };
}

// Filter 1: OCI Container Syscall Policy (arch check, x32 guard, mmap W^X check, allowlist)
fn int build_oci_filter(bpf::SockFilter* out)
{
	int n = 0;
	// 0: load arch (offset 4)
	out[n++] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_ABS, 4);
	// 1: arch == x86_64 ? next : kill
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, AUDIT_ARCH_X86_64, 1, 0);
	// 2: kill process
	out[n++] = stmt(bpf::BPF_RET | bpf::BPF_K, bpf::SECCOMP_RET_KILL_PROCESS);
	// 3: load nr (offset 0)
	out[n++] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_ABS, 0);
	// 4: reject x32 bit (>= 0x40000000)
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JGE | bpf::BPF_K, 0x40000000, 0, 1);
	// 5: ERRNO(EPERM)
	out[n++] = stmt(bpf::BPF_RET | bpf::BPF_K, bpf::SECCOMP_RET_ERRNO | EPERM);
	// 6..10: allow read, write, close, futex, exit_group
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, SYS_READ, 11, 0);
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, SYS_WRITE, 10, 0);
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, SYS_CLOSE, 9, 0);
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, SYS_FUTEX, 8, 0);
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, SYS_EXITG, 7, 0);
	// 11: check mmap -> inspect arg2 (prot, offset 32) for PROT_WRITE|PROT_EXEC (0x6)
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, SYS_MMAP, 2, 0);
	// 12: check ptrace/mount -> KILL_PROCESS
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, SYS_PTRACE, 6, 0);
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, SYS_MOUNT, 5, 6);
	// 14: mmap handler -> load arg2 low word (offset 32)
	out[n++] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_ABS, 32);
	// 15: check W|X bits (0x2 | 0x4 = 0x6): if (A & 6) == 6 -> deny
	out[n++] = stmt(bpf::BPF_ALU | bpf::BPF_AND | bpf::BPF_K, 0x06);
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, 0x06, 2, 0);
	// 17: Allow
	out[n++] = stmt(bpf::BPF_RET | bpf::BPF_K, bpf::SECCOMP_RET_ALLOW);
	// 18: Allow target (reached from 11->18? wait: 6+1+11=18? Check indices!)
	// 18: Kill
	out[n++] = stmt(bpf::BPF_RET | bpf::BPF_K, bpf::SECCOMP_RET_KILL_PROCESS);
	// 19: ERRNO(EPERM)
	out[n++] = stmt(bpf::BPF_RET | bpf::BPF_K, bpf::SECCOMP_RET_ERRNO | EPERM);
	// 20: ERRNO(ENOSYS)
	out[n++] = stmt(bpf::BPF_RET | bpf::BPF_K, bpf::SECCOMP_RET_ERRNO | ENOSYS);

	// Fix exact jump offsets relative to pc+1:
	// 6 -> Allow(17): 17 - 7 = 10
	out[6].jt = 10;
	// 7 -> Allow(17): 17 - 8 = 9
	out[7].jt = 9;
	// 8 -> Allow(17): 17 - 9 = 8
	out[8].jt = 8;
	// 9 -> Allow(17): 17 - 10 = 7
	out[9].jt = 7;
	// 10 -> Allow(17): 17 - 11 = 6
	out[10].jt = 6;
	// 11 -> mmap(14): 14 - 12 = 2
	out[11].jt = 2;
	// 12 -> Kill(18): 18 - 13 = 5
	out[12].jt = 5;
	// 13 -> Kill(18) : ENOSYS(20): 18-14=4, 20-14=6
	out[13].jt = 4;
	out[13].jf = 6;
	// 16 -> EPERM(19) : Allow(17): 19-17=2, 17-17=0
	out[16].jt = 2;
	out[16].jf = 0;
	return n;
}

// Filter 2: Network & Scratch-Register Policy using M[0..3], TAX/TXA, ALU ops
fn int build_net_filter(bpf::SockFilter* out)
{
	int n = 0;
	// 0: load pkt len -> M[0]
	out[n++] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_LEN, 0);
	out[n++] = stmt(bpf::BPF_ST, 0);
	// 2: load nr -> M[1], TAX
	out[n++] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_ABS, 0);
	out[n++] = stmt(bpf::BPF_ST, 1);
	out[n++] = stmt(bpf::BPF_MISC | bpf::BPF_TAX, 0);
	// 5: check SYS_SOCKET (41)
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, SYS_SOCKET, 0, 7);
	// 6: load arg0 (domain, offset 16) -> M[2]
	out[n++] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_ABS, 16);
	out[n++] = stmt(bpf::BPF_ST, 2);
	// 8: load arg1 (type, offset 24) & 0xf -> M[3]
	out[n++] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_ABS, 24);
	out[n++] = stmt(bpf::BPF_ALU | bpf::BPF_AND | bpf::BPF_K, 0x0f);
	out[n++] = stmt(bpf::BPF_ST, 3);
	// 11: allow only SOCK_STREAM (1) or SOCK_DGRAM (2)
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, 1, 5, 0);
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, 2, 4, 5);
	// 13: not SYS_SOCKET -> TXA, check SYS_CLONE (56)
	out[n++] = stmt(bpf::BPF_MISC | bpf::BPF_TXA, 0);
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JEQ | bpf::BPF_K, SYS_CLONE, 0, 3);
	// 15: clone arg0 (offset 16): forbid CLONE_NEWUSER (0x10000000)
	out[n++] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_ABS, 16);
	out[n++] = jump(bpf::BPF_JMP | bpf::BPF_JSET | bpf::BPF_K, 0x10000000, 2, 0);
	// 17: Allow
	out[n++] = stmt(bpf::BPF_RET | bpf::BPF_K, bpf::SECCOMP_RET_ALLOW);
	// 18: ERRNO(EACCES)
	out[n++] = stmt(bpf::BPF_RET | bpf::BPF_K, bpf::SECCOMP_RET_ERRNO | EACCES);
	// 19: trace fallback returning computed M[0] ^ M[1] masked into ERRNO
	out[n++] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_MEM, 1);
	out[n++] = stmt(bpf::BPF_LDX | bpf::BPF_W | bpf::BPF_MEM, 0);
	out[n++] = stmt(bpf::BPF_ALU | bpf::BPF_ADD | bpf::BPF_X, 0);
	out[n++] = stmt(bpf::BPF_ALU | bpf::BPF_AND | bpf::BPF_K, 0xff);
	out[n++] = stmt(bpf::BPF_ALU | bpf::BPF_OR | bpf::BPF_K, bpf::SECCOMP_RET_ERRNO);
	out[n++] = stmt(bpf::BPF_RET | bpf::BPF_A, 0);

	// Fix jump targets:
	// 5: jt=0 -> 6, jf=7 -> 13 (13 - 6 = 7)
	out[5].jt = 0; out[5].jf = 7;
	// 11: jt=5 -> 17 (17 - 12 = 5)
	out[11].jt = 5;
	// 12: jt=4 -> 17 (17 - 13 = 4), jf=5 -> 18 (18 - 13 = 5)
	out[12].jt = 4; out[12].jf = 5;
	// 14: jt=0 -> 15, jf=4 -> 19 (19 - 15 = 4)
	out[14].jt = 0; out[14].jf = 4;
	// 16: jt=2 -> 19? Wait: forbid CLONE_NEWUSER -> EACCES(18): 18-17=1, allow(17): 17-17=0
	out[16].jt = 1; out[16].jf = 0;
	return n;
}

// Build 4 intentionally invalid filters to test verifier rejection
fn int build_bad_filter(int which, bpf::SockFilter* out)
{
	switch (which)
	{
		case 0: // Out-of-bounds jump
			out[0] = jump(bpf::BPF_JMP | bpf::BPF_JA, 5, 0, 0);
			out[1] = stmt(bpf::BPF_RET | bpf::BPF_K, bpf::SECCOMP_RET_ALLOW);
			return 2;
		case 1: // Unaligned packet load (offset 3)
			out[0] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_ABS, 3);
			out[1] = stmt(bpf::BPF_RET | bpf::BPF_A, 0);
			return 2;
		case 2: // Uninitialized scratch M[3] read
			out[0] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_MEM, 3);
			out[1] = stmt(bpf::BPF_RET | bpf::BPF_A, 0);
			return 2;
		default: // Division by constant 0
			out[0] = stmt(bpf::BPF_LD | bpf::BPF_W | bpf::BPF_IMM, 42);
			out[1] = stmt(bpf::BPF_ALU | bpf::BPF_DIV | bpf::BPF_K, 0);
			out[2] = stmt(bpf::BPF_RET | bpf::BPF_A, 0);
			return 3;
	}
}
