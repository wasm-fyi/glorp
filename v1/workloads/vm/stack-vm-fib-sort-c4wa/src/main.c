int run_stack_vm(int *code, int *stack, int *locals) {
    int pc = 0;
    int sp = 0;
    int steps = 0;
    for (; steps < 4096; steps++) {
        int op = code[pc];
        pc++;
        if (op == 0) break;
        else if (op == 1) { stack[sp] = code[pc]; sp++; pc++; }
        else if (op == 2) { stack[sp] = locals[code[pc]]; sp++; pc++; }
        else if (op == 3) { sp--; locals[code[pc]] = stack[sp]; pc++; }
        else if (op == 4) { sp--; stack[sp - 1] = stack[sp - 1] + stack[sp]; }
        else if (op == 5) { sp--; stack[sp - 1] = stack[sp - 1] - stack[sp]; }
        else if (op == 6) { sp--; stack[sp - 1] = (stack[sp - 1] < stack[sp]) ? 1 : 0; }
        else if (op == 7) { int tgt = code[pc]; pc++; sp--; if (stack[sp] != 0) pc = tgt; }
        else if (op == 8) { pc = code[pc]; }
        else if (op == 9) { stack[sp] = stack[sp - 1]; sp++; }
    }
    return sp > 0 ? stack[sp - 1] : 0;
}

extern int benchmark() {
    int *code = (int *)1024;
    int *stack = (int *)4096;
    int *locals = (int *)8192;
    int *arr = (int *)12288;
    int n;
    int i;
    int j;
    int acc = -2128831035;

    code[0] = 1; code[1] = 0; code[2] = 3; code[3] = 1;
    code[4] = 1; code[5] = 1; code[6] = 3; code[7] = 2;
    code[8] = 1; code[9] = 0; code[10] = 3; code[11] = 3;
    code[12] = 2; code[13] = 3; code[14] = 2; code[15] = 0;
    code[16] = 6; code[17] = 7; code[18] = 22; code[19] = 8; code[20] = 44;
    code[21] = 0;
    code[22] = 2; code[23] = 1; code[24] = 2; code[25] = 2;
    code[26] = 4; code[27] = 3; code[28] = 4;
    code[29] = 2; code[30] = 2; code[31] = 3; code[32] = 1;
    code[33] = 2; code[34] = 4; code[35] = 3; code[36] = 2;
    code[37] = 2; code[38] = 3; code[39] = 1; code[40] = 1;
    code[41] = 4; code[42] = 3; code[43] = 3;
    code[44] = 2; code[45] = 1; code[46] = 0;
    code[44] = 8; code[45] = 12;
    code[46] = 2; code[47] = 1; code[48] = 0;
    code[20] = 46;

    for (n = 0; n < 32; n++) {
        locals[0] = (n % 24) + 5;
        arr[n] = run_stack_vm(code, stack, locals) ^ (n * 197);
    }

    for (i = 1; i < 32; i++) {
        int key = arr[i];
        j = i - 1;
        for (; j >= 0 && arr[j] > key; j--) {
            arr[j + 1] = arr[j];
        }
        arr[j + 1] = key;
    }

    for (i = 0; i < 32; i++) {
        acc = (acc ^ (arr[i] + i * 31)) * 16777619;
    }
    return acc;
}
