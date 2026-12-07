# runtime/windows_amd64/effect.s — zero-CRT, zero-GC one-shot delimited
# continuation runtime + Win32 CreateThread trampoline for FinCore on Windows x64.
#
# fc_cont layout (80 bytes, 8-byte aligned on handler's stack frame):
#   +0:  parent_rsp  (u64) — saved handler %rsp
#   +8:  child_rsp   (u64) — saved delimited computation %rsp
#   +16: state       (u64) — 0=running, 1=suspended, 2=done, 3=unwinding
#   +24: op_idx      (u64) — 1-based operation index (0=completed)
#   +32: arg_ptr     (u64) — pointer to op args on child stack
#   +40: ret_ptr     (u64) — pointer to op return slot on child stack
#   +48: stack_base  (u64) — base of acquired bounded child stack
#   +56: stack_slot  (u64) — slot index in bounded pool
#   +64: body_fn     (u64) — body thunk code pointer
#   +72: body_env    (u64) — body thunk closure env (%r12)

.text

.equ CONT_STACK_SIZE,  (64 * 1024)
.equ CONT_POOL_SLOTS,  64

.equ CONT_RUNNING,     0
.equ CONT_SUSPENDED,   1
.equ CONT_DONE,        2
.equ CONT_UNWINDING,   3

# _fc_rt_cont_start(%rdi = cont, %rsi = body_fn, %rdx = body_env) -> %rax = op_idx (0=done, >=1=op)
.global _fc_rt_cont_start
_fc_rt_cont_start:
    pushq   %rbx
    pushq   %rbp
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15

    movq    %rdi, %rbx          # cont
    movq    %rsi, 64(%rbx)      # body_fn
    movq    %rdx, 72(%rbx)      # body_env
    movq    $CONT_RUNNING, 16(%rbx)
    movq    $0, 24(%rbx)
    movq    $0, 32(%rbx)
    movq    $0, 40(%rbx)

    xorq    %rcx, %rcx
    leaq    _fc_cont_pool_used(%rip), %r8
.L_cs_find:
    cmpq    $CONT_POOL_SLOTS, %rcx
    jae     .L_cs_pool_full
    movb    $1, %al
    xchgb   %al, (%r8, %rcx)
    testb   %al, %al
    jz      .L_cs_got
    incq    %rcx
    jmp     .L_cs_find

.L_cs_got:
    movq    %rcx, 56(%rbx)      # stack_slot
    imulq   $CONT_STACK_SIZE, %rcx, %rax
    leaq    _fc_cont_stacks(%rip), %r9
    addq    %r9, %rax
    movq    %rax, 48(%rbx)      # stack_base

    movq    %rsp, 0(%rbx)

    addq    $CONT_STACK_SIZE, %rax
    movq    %rax, %rsp

    subq    $16, %rsp
    movq    %rbx, 0(%rsp)

    xorq    %rbp, %rbp
    movq    72(%rbx), %r12
    movq    64(%rbx), %rax
    call    *%rax

    movq    0(%rsp), %rbx
    movq    $CONT_DONE, 16(%rbx)
    movq    $0, 24(%rbx)

    movq    56(%rbx), %rcx
    leaq    _fc_cont_pool_used(%rip), %r8
    movq    0(%rbx), %rsp
    movb    $0, (%r8, %rcx)

    xorq    %rax, %rax
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbp
    popq    %rbx
    ret

.L_cs_pool_full:
    leaq    .L_cont_full_msg(%rip), %rdi
    movq    $36, %rsi
    call    _fc_rt_panic

# _fc_rt_cont_yield(%rdi = cont, %rsi = op_idx, %rdx = arg_ptr, %rcx = ret_ptr) -> %rax (0=resumed, 1=abort)
.global _fc_rt_cont_yield
_fc_rt_cont_yield:
    cmpq    $CONT_UNWINDING, 16(%rdi)
    je      .L_cy_abort_now

    pushq   %rbx
    pushq   %rbp
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15

    movq    %rsp, 8(%rdi)       # child_rsp
    movq    $CONT_SUSPENDED, 16(%rdi)
    movq    %rsi, 24(%rdi)      # op_idx
    movq    %rdx, 32(%rdi)      # arg_ptr
    movq    %rcx, 40(%rdi)      # ret_ptr

    movq    %rsi, %rax
    movq    0(%rdi), %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbp
    popq    %rbx
    ret

.L_cy_abort_now:
    movq    $1, %rax
    ret

# _fc_rt_cont_resume(%rdi = cont) -> %rax = next_op_idx (0=done, >=1=op)
.global _fc_rt_cont_resume
_fc_rt_cont_resume:
    pushq   %rbx
    pushq   %rbp
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15

    movq    %rsp, 0(%rdi)
    movq    $CONT_RUNNING, 16(%rdi)

    movq    8(%rdi), %rsp
    xorq    %rax, %rax
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbp
    popq    %rbx
    ret

# _fc_rt_cont_abort(%rdi = cont)
.global _fc_rt_cont_abort
_fc_rt_cont_abort:
    cmpq    $CONT_SUSPENDED, 16(%rdi)
    jne     .L_ca_done

    pushq   %rbx
    pushq   %rbp
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15

    movq    %rsp, 0(%rdi)
    movq    $CONT_UNWINDING, 16(%rdi)

    movq    8(%rdi), %rsp
    movq    $1, %rax
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbp
    popq    %rbx
    ret

.L_ca_done:
    ret

# _fc_rt_cont_start_on(%rdi = cont, %rsi = stack_top, %rdx = body_fn, %rcx = body_env) -> %rax = op_idx (0=done, >=1=op)
.global _fc_rt_cont_start_on
_fc_rt_cont_start_on:
    pushq   %rbx
    pushq   %rbp
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15

    movq    %rdi, %rbx          # cont
    movq    %rdx, 64(%rbx)      # body_fn
    movq    %rcx, 72(%rbx)      # body_env
    movq    $CONT_RUNNING, 16(%rbx)
    movq    $0, 24(%rbx)
    movq    $0, 32(%rbx)
    movq    $0, 40(%rbx)
    movq    %rsi, 48(%rbx)      # stack_top
    movq    $-1, 56(%rbx)       # caller-owned stack (no pool slot)

    movq    %rsp, 0(%rbx)

    movq    %rsi, %rsp
    andq    $-16, %rsp
    subq    $16, %rsp
    movq    %rbx, 0(%rsp)

    xorq    %rbp, %rbp
    movq    72(%rbx), %r12
    movq    64(%rbx), %rax
    call    *%rax

    movq    0(%rsp), %rbx
    movq    $CONT_DONE, 16(%rbx)
    movq    $0, 24(%rbx)

    movq    0(%rbx), %rsp
    xorq    %rax, %rax
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbp
    popq    %rbx
    ret

# _fc_rt_os_thread_spawn(%rdi = stack_top, %rsi = entry_fn, %rdx = arg) -> %rax = tid (>0) or -1
# Win32 CreateThread trampoline for pure-FinCore schedulers (std/fiber on windows).
# Uses the top 16 bytes of caller's reserved worker stack_top to pass (entry_fn, arg)
# cleanly with zero extra heap allocation, preserving all Win64 callee-saved registers.
.global _fc_rt_os_thread_spawn
_fc_rt_os_thread_spawn:
    pushq   %rbx
    subq    $64, %rsp               # 32B shadow + 16B stack args + 8B tid + alignment
    movq    %rdi, %r10
    andq    $-16, %r10
    subq    $16, %r10
    movq    %rsi, 0(%r10)           # entry_fn (MS x64 exportc)
    movq    %rdx, 8(%r10)           # arg
    xorq    %rcx, %rcx              # lpThreadAttributes = NULL
    xorq    %rdx, %rdx              # dwStackSize = default
    leaq    .L_win_ots_tramp(%rip), %r8
    movq    %r10, %r9               # lpParameter = &{entry_fn, arg}
    movq    $0, 32(%rsp)            # dwCreationFlags = 0
    leaq    48(%rsp), %rax
    movq    %rax, 40(%rsp)          # lpThreadId = &tid
    movl    $0, 48(%rsp)
    call    *__imp_CreateThread(%rip)
    testq   %rax, %rax
    jz      .L_win_ots_fail
    movq    %rax, %rcx
    call    *__imp_CloseHandle(%rip)
    movl    48(%rsp), %eax
    testq   %rax, %rax
    jnz     .L_win_ots_ok
    movq    $1, %rax
.L_win_ots_ok:
    addq    $64, %rsp
    popq    %rbx
    ret
.L_win_ots_fail:
    movq    $-1, %rax
    addq    $64, %rsp
    popq    %rbx
    ret

.L_win_ots_tramp:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %rsi
    pushq   %rdi
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $40, %rsp               # 32B shadow + 16-byte alignment (8 pushes + ret = 72 -> +40 = 112)
    movq    0(%rcx), %rax           # entry_fn
    movq    8(%rcx), %rcx           # arg in %rcx (MS x64 ABI for exportc func)
    call    *%rax
    xorl    %eax, %eax
    addq    $40, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rdi
    popq    %rsi
    popq    %rbx
    popq    %rbp
    ret

.section .rodata
.L_cont_full_msg: .ascii "panic: continuation stack pool full\n"

.section .bss
.balign 8
_fc_cont_pool_used: .skip CONT_POOL_SLOTS
.balign 16
_fc_cont_stacks:    .skip (CONT_POOL_SLOTS * CONT_STACK_SIZE)
