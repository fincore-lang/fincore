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

# _fc_rt_os_thread_spawn(%rdi = stack_top, %rsi = entry_fn, %rdx = arg) -> %rax = Win32 HANDLE or 0
# Returns the live Win32 thread HANDLE (consumed by _fc_rt_os_thread_join).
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
    addq    $64, %rsp
    popq    %rbx
    ret

# _fc_rt_os_thread_join(%rdi = Win32 HANDLE)
.global _fc_rt_os_thread_join
_fc_rt_os_thread_join:
    testq   %rdi, %rdi
    jz      .L_win_otj_done
    pushq   %rbx
    subq    $32, %rsp
    movq    %rdi, %rbx
    movq    %rbx, %rcx
    movl    $-1, %edx               # INFINITE
    call    *__imp_WaitForSingleObject(%rip)
    movq    %rbx, %rcx
    call    *__imp_CloseHandle(%rip)
    addq    $32, %rsp
    popq    %rbx
.L_win_otj_done:
    ret

# _fc_rt_memmap_alloc(%rdi = size_bytes) -> (%rax = MemMap handle, %rdx = errID)
.global _fc_rt_memmap_alloc
_fc_rt_memmap_alloc:
    testq   %rdi, %rdi
    jz      .L_wmma_fail
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    subq    $48, %rsp
    movq    %rdi, %rbx
    leaq    16(%rbx), %r12
    addq    $4095, %r12
    andq    $-4096, %r12
    xorq    %rcx, %rcx
    movq    %r12, %rdx
    movq    $0x3000, %r8            # MEM_COMMIT|MEM_RESERVE
    movq    $4, %r9                 # PAGE_READWRITE
    call    *__imp_VirtualAlloc(%rip)
    testq   %rax, %rax
    jz      .L_wmma_fail_pop
    movq    %rbx, 0(%rax)
    movq    %r12, 8(%rax)
    xorq    %rdx, %rdx
    addq    $48, %rsp
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret
.L_wmma_fail_pop:
    addq    $48, %rsp
    popq    %r12
    popq    %rbx
    popq    %rbp
.L_wmma_fail:
    xorq    %rax, %rax
    movq    $9, %rdx                # ErrArenaFull (9)
    ret

# _fc_rt_memmap_free(%rdi = MemMap handle)
.global _fc_rt_memmap_free
_fc_rt_memmap_free:
    testq   %rdi, %rdi
    jz      .L_wmmf_done
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $32, %rsp
    movq    %rdi, %rcx
    xorq    %rdx, %rdx
    movq    $0x8000, %r8            # MEM_RELEASE
    call    *__imp_VirtualFree(%rip)
    addq    $32, %rsp
    popq    %rbp
.L_wmmf_done:
    ret

.global _fc_rt_memmap_bytes
_fc_rt_memmap_bytes:
    testq   %rdi, %rdi
    jz      .L_wmmb_nil
    leaq    16(%rdi), %rax
    movq    0(%rdi), %rdx
    ret
.L_wmmb_nil:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    ret

.global _fc_rt_memmap_len
_fc_rt_memmap_len:
    testq   %rdi, %rdi
    jz      .L_wmml_zero
    movq    0(%rdi), %rax
    ret
.L_wmml_zero:
    xorq    %rax, %rax
    ret

# Active fiber continuation table helpers (lock-free TSO lookup by %rsp range).
.L_ac_acquire:
    leaq    _fc_active_conts(%rip), %r10
    xorq    %rcx, %rcx
.L_aca_loop:
    cmpq    $64, %rcx
    jae     .L_aca_full
    xorq    %rax, %rax
    movq    $1, %rdx
    lock cmpxchgq %rdx, 0(%r10)
    je      .L_aca_got
    addq    $24, %r10
    incq    %rcx
    jmp     .L_aca_loop
.L_aca_got:
    movq    %rbx, 16(%r10)
    movq    56(%rbx), %rax
    movq    %rax, 8(%r10)
    movq    48(%rbx), %rax
    movq    %rax, 0(%r10)
    movq    %rcx, 88(%rbx)
    ret
.L_aca_full:
    movq    $-1, 88(%rbx)
    ret

.L_ac_release:
    movq    88(%rbx), %rax
    testq   %rax, %rax
    js      .L_acr_done
    imulq   $24, %rax, %rax
    leaq    _fc_active_conts(%rip), %r10
    addq    %rax, %r10
    movq    $0, 8(%r10)
    movq    $0, 16(%r10)
    movq    $0, 0(%r10)
    movq    $-1, 88(%rbx)
.L_acr_done:
    ret

.L_ac_find:
    leaq    _fc_active_conts(%rip), %r10
    xorq    %rcx, %rcx
.L_acf_loop:
    cmpq    $64, %rcx
    jae     .L_acf_none
    movq    0(%r10), %r8
    cmpq    $1, %r8
    jbe     .L_acf_next
    movq    8(%r10), %r9
    cmpq    %r8, %r11
    jb      .L_acf_next
    cmpq    %r9, %r11
    jae     .L_acf_next
    movq    16(%r10), %rax
    ret
.L_acf_next:
    addq    $24, %r10
    incq    %rcx
    jmp     .L_acf_loop
.L_acf_none:
    xorq    %rax, %rax
    ret

.global _fc_rt_cont_start_on_typed
_fc_rt_cont_start_on_typed:
    testq   %rdi, %rdi
    jz      .L_csot_zero
    testq   %rcx, %rcx
    jz      .L_csot_zero
    movq    %rdx, %rax
    subq    %rsi, %rax
    cmpq    $256, %rax
    jb      .L_csot_zero
    pushq   %rbx
    pushq   %rbp
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15

    movq    %rdi, %rbx
    movq    %rsi, 48(%rbx)
    movq    %rdx, 56(%rbx)
    movq    %rcx, 64(%rbx)
    movq    %r8, 72(%rbx)
    movq    %r9, 80(%rbx)
    movq    $-1, 88(%rbx)
    movq    $CONT_RUNNING, 16(%rbx)
    movq    $0, 24(%rbx)
    movq    $0, 32(%rbx)
    movq    $0, 40(%rbx)
    movq    %rsp, 0(%rbx)

    call    .L_ac_acquire

    movq    56(%rbx), %rsp
    andq    $-16, %rsp
    subq    $16, %rsp
    movq    %rbx, 0(%rsp)

    xorq    %rbp, %rbp
    movq    72(%rbx), %r12
    movq    64(%rbx), %rax
    call    *%rax

    movq    0(%rsp), %rbx
    call    .L_ac_release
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
.L_csot_zero:
    xorq    %rax, %rax
    ret

.global _fc_rt_cont_resume_val
_fc_rt_cont_resume_val:
    testq   %rdi, %rdi
    jz      .L_crv_zero
    cmpq    $CONT_SUSPENDED, 16(%rdi)
    jne     .L_crv_zero
    pushq   %rbx
    pushq   %rbp
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15

    movq    %rdi, %rbx
    movq    %rsi, %r12
    movq    %rsp, 0(%rbx)
    movq    $CONT_RUNNING, 16(%rbx)
    call    .L_ac_acquire

    movq    %r12, %rax
    movq    8(%rbx), %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbp
    popq    %rbx
    ret
.L_crv_zero:
    xorq    %rax, %rax
    ret

.global _fc_rt_cont_yield_cur
_fc_rt_cont_yield_cur:
    movq    %rsp, %r11
    call    .L_ac_find
    testq   %rax, %rax
    jz      .L_cyc_none
    cmpq    $CONT_UNWINDING, 16(%rax)
    je      .L_cyc_abort

    pushq   %rbx
    pushq   %rbp
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15

    movq    %rax, %rbx
    movq    %rdi, %r12
    movq    %rsp, 8(%rbx)
    movq    $CONT_SUSPENDED, 16(%rbx)
    movq    %rdi, 24(%rbx)
    movq    %rsi, 32(%rbx)
    movq    %rdx, 40(%rbx)
    call    .L_ac_release

    movq    %r12, %rax
    movq    0(%rbx), %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbp
    popq    %rbx
    ret
.L_cyc_abort:
    movq    $1, %rax
    ret
.L_cyc_none:
    xorq    %rax, %rax
    ret

.global _fc_rt_cont_tag
_fc_rt_cont_tag:
    movq    %rsp, %r11
    call    .L_ac_find
    testq   %rax, %rax
    jz      .L_ct_zero
    movq    80(%rax), %rax
    ret
.L_ct_zero:
    xorq    %rax, %rax
    ret

.global _fc_rt_clone_closure
_fc_rt_clone_closure:
    testq   %rdx, %rdx
    jz      .L_cc_empty
    movq    -8(%rdx), %rcx
    testq   %rcx, %rcx
    jz      .L_cc_empty
    cmpq    %rsi, %rcx
    ja      .L_cc_fail
    movq    %rdi, %rax
    movq    %rdx, %rsi
    rep movsb
    movq    $1, %rdx
    ret
.L_cc_empty:
    xorq    %rax, %rax
    movq    $1, %rdx
    ret
.L_cc_fail:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    ret

.global _fc_rt_os_thread_spawn_typed
_fc_rt_os_thread_spawn_typed:
    pushq   %rbx
    subq    $64, %rsp
    movq    %rdi, %r10
    andq    $-16, %r10
    subq    $32, %r10
    movq    %rsi, 0(%r10)           # entry_fn
    movq    %rdx, 8(%r10)           # sys_ev
    movq    %rcx, 16(%r10)          # ctx_ptr
    xorq    %rcx, %rcx
    xorq    %rdx, %rdx
    leaq    .L_win_otst_tramp(%rip), %r8
    movq    %r10, %r9
    movq    $0, 32(%rsp)
    leaq    48(%rsp), %rax
    movq    %rax, 40(%rsp)
    movl    $0, 48(%rsp)
    call    *__imp_CreateThread(%rip)
    addq    $64, %rsp
    popq    %rbx
    ret

.L_win_otst_tramp:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %rsi
    pushq   %rdi
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $56, %rsp               # 8 pushes + ret = 72 -> +56 = 128 (16-byte aligned)
    movq    0(%rcx), %rax           # entry_fn
    movq    8(%rcx), %rdx           # sys_ev
    movq    16(%rcx), %r8           # ctx_ptr
    movq    %rdx, 0(%rsp)           # arg0: sys_ev (+16(%rbp) in FinCore ABI)
    movq    %r8, 8(%rsp)            # arg1: ctx_ptr (+24(%rbp) in FinCore ABI)
    xorq    %r12, %r12
    call    *%rax
    xorl    %eax, %eax
    addq    $56, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rdi
    popq    %rsi
    popq    %rbx
    popq    %rbp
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
.balign 8
_fc_active_conts:   .skip (64 * 24)
.balign 16
_fc_cont_stacks:    .skip (CONT_POOL_SLOTS * CONT_STACK_SIZE)
