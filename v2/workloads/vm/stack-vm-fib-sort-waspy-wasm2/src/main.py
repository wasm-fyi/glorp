def run_vm(code: list[int], code_len: int, stack: list[int], locals_arr: list[int]) -> int:
    # Opcodes: 1=PUSH, 2=LOAD, 3=STORE, 4=ADD, 5=SUB, 6=MUL, 7=MOD, 8=LT, 9=JZ, 10=JMP, 11=HALT
    pc: int = 0
    sp: int = 0
    while pc < code_len:
        op: int = code[pc]
        pc = pc + 1
        if op == 1:
            stack[sp] = code[pc]
            sp = sp + 1
            pc = pc + 1
        elif op == 2:
            stack[sp] = locals_arr[code[pc]]
            sp = sp + 1
            pc = pc + 1
        elif op == 3:
            sp = sp - 1
            locals_arr[code[pc]] = stack[sp]
            pc = pc + 1
        elif op == 4:
            sp = sp - 1
            stack[sp - 1] = stack[sp - 1] + stack[sp]
        elif op == 5:
            sp = sp - 1
            stack[sp - 1] = stack[sp - 1] - stack[sp]
        elif op == 6:
            sp = sp - 1
            stack[sp - 1] = stack[sp - 1] * stack[sp]
        elif op == 7:
            sp = sp - 1
            stack[sp - 1] = stack[sp - 1] % stack[sp]
        elif op == 8:
            sp = sp - 1
            stack[sp - 1] = 1 if stack[sp - 1] < stack[sp] else 0
        elif op == 9:
            target: int = code[pc]
            pc = pc + 1
            sp = sp - 1
            if stack[sp] == 0:
                pc = target
        elif op == 10:
            pc = code[pc]
        elif op == 11:
            break
    return stack[sp - 1] if sp > 0 else 0


def benchmark() -> int:
    # Program: iterative Fibonacci mod 65521 using locals: 0=n, 1=a, 2=b, 3=tmp
    code: list[int] = [
        1, 0, 3, 1,       # a = 0
        1, 1, 3, 2,       # b = 1
        # loop @ pc=8: if n < 1 goto 44
        2, 0, 1, 1, 8, 9, 17, 10, 44,
        # body @ pc=17: tmp = (a + b) % 65521; a = b; b = tmp; n = n - 1; jmp 8
        2, 1, 2, 2, 4, 1, 65521, 7, 3, 3,
        2, 2, 3, 1,
        2, 3, 3, 2,
        2, 0, 1, 1, 5, 3, 0,
        10, 8,
        # halt @ pc=44: push a; halt
        2, 1, 11,
    ]
    stack: list[int] = [0] * 32
    locals_arr: list[int] = [0] * 8
    results: list[int] = [0] * 32

    checksum: int = 0
    k: int = 0
    while k < 32:
        locals_arr[0] = 15 + ((k * 7) % 45)
        results[k] = run_vm(code, 47, stack, locals_arr)
        k = k + 1

    # Insertion sort the VM results
    i: int = 1
    while i < 32:
        key: int = results[i]
        j: int = i - 1
        while j >= 0 and results[j] > key:
            results[j + 1] = results[j]
            j = j - 1
        results[j + 1] = key
        i = i + 1

    i = 0
    while i < 32:
        checksum = (checksum * 31 + results[i]) % 16777213
        i = i + 1
    return checksum
