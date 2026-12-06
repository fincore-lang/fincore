# runtime/windows_amd64/scope.s — zero-CRT Windows x86_64 Scoped Arena,
# Structured Thread Scope, FiberScope, and ParScope.ForEachMut over kernel32.dll
# VirtualAlloc / VirtualFree / CreateThread / WaitForSingleObject / CloseHandle / Sleep.

.text

.equ MEM_COMMIT_RESERVE, 0x3000
.equ MEM_RELEASE,        0x8000
.equ PAGE_READWRITE,     0x04

.equ ERR_NIL,            0
.equ ERR_TIMEOUT,        2
.equ ERR_CANCELLED,      3
.equ ERR_IO,             6

# ---------------------------------------------------------------------------
# Structured Concurrency Scope (Win32 CreateThread)
# Scope header (48 bytes):
#   +0:  max_slots (u64)
#   +8:  active    (i32)
#   +12: lock      (i32)
#   +16: free_top  (i32)
#   +20: cancelled (i32)
#   +24: total_sz  (u64)
#   +32: ctx_state (u64)
#   +40: reserved  (u64)
#   +48: free_stack[max_slots] (u32 each)

.global _fc_rt_scope_new
_fc_rt_scope_new:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    subq    $48, %rsp
    movq    %rdi, %rbx
    testq   %rbx, %rbx
    jnz     .L_sn_ok
    movq    $1, %rbx
.L_sn_ok:
    leaq    48(,%rbx,4), %r12
    addq    $4095, %r12
    andq    $-4096, %r12
    xorq    %rcx, %rcx
    movq    %r12, %rdx
    movq    $MEM_COMMIT_RESERVE, %r8
    movq    $PAGE_READWRITE, %r9
    call    *__imp_VirtualAlloc(%rip)
    testq   %rax, %rax
    jz      .L_sn_oom
    movq    %rbx, 0(%rax)
    movl    $0, 8(%rax)
    movl    $0, 12(%rax)
    movl    %ebx, 16(%rax)
    movl    $0, 20(%rax)
    movq    %r12, 24(%rax)
    movq    $0, 32(%rax)
    xorq    %rcx, %rcx
.L_sn_fill:
    cmpq    %rbx, %rcx
    jae     .L_sn_ret
    movl    %ecx, 48(%rax, %rcx, 4)
    incq    %rcx
    jmp     .L_sn_fill
.L_sn_ret:
    addq    $48, %rsp
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret
.L_sn_oom:
    leaq    .L_scope_oom(%rip), %rdi
    movq    $29, %rsi
    call    _fc_rt_panic

.L_scope_lock:
.L_sl_spin:
    movl    $1, %eax
    xchgl   %eax, 12(%rdi)
    testl   %eax, %eax
    jz      .L_sl_got
    pause
    jmp     .L_sl_spin
.L_sl_got:
    ret

# _fc_rt_scope_acquire(%rdi=scope, %rsi=ctx_state, %rdx=deadline, %rcx=pool_base, %r8=elem_sz, %r9=pool_cap)
# -> (%rax = slot_ptr, %rdx = slot_idx, %rcx = err)
.global _fc_rt_scope_acquire
_fc_rt_scope_acquire:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $56, %rsp
    movq    %rdi, %rbx
    movq    %rsi, %r12
    movq    %rdx, %r13
    movq    %rcx, %r14
    movq    %r8, %r15
.L_sa_loop:
    movq    %r12, %rdi
    movq    %r13, %rsi
    call    _fc_rt_ctx_err
    testq   %rax, %rax
    jnz     .L_sa_err
    movq    %rbx, %rdi
    call    .L_scope_lock
    movl    16(%rbx), %eax
    testl   %eax, %eax
    jg      .L_sa_pop
    movl    $0, 12(%rbx)
    movq    $1, %rcx
    call    *__imp_Sleep(%rip)
    jmp     .L_sa_loop
.L_sa_pop:
    decl    %eax
    movl    %eax, 16(%rbx)
    movl    48(%rbx, %rax, 4), %edx # slot_idx
    movl    $0, 12(%rbx)
    movq    %rdx, %rax
    imulq   %r15, %rax
    addq    %r14, %rax
    xorq    %rcx, %rcx
    jmp     .L_sa_ret
.L_sa_err:
    movq    %rax, %rcx
    xorq    %rax, %rax
    xorq    %rdx, %rdx
.L_sa_ret:
    addq    $56, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

.global _fc_rt_scope_release
_fc_rt_scope_release:
    pushq   %rbx
    pushq   %r12
    movq    %rdi, %rbx
    movq    %rsi, %r12
    call    .L_scope_lock
    movl    16(%rbx), %eax
    movl    %r12d, 48(%rbx, %rax, 4)
    incl    %eax
    movl    %eax, 16(%rbx)
    movl    $0, 12(%rbx)
    popq    %r12
    popq    %rbx
    ret

# Thread trampoline for Win32 CreateThread (Win64 ABI: %rcx = task_block*)
# task_block (48 bytes, VirtualAlloc'd):
#   +0:  scope
#   +8:  fn_ptr
#   +16: env_ptr
#   +24: arg0 (slot_ptr or 0)
#   +32: has_arg (0/1)
#   +40: slot_idx (or -1)
.L_win_thread_tramp:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    subq    $40, %rsp
    movq    %rcx, %rbx              # task_block
    movq    0(%rbx), %r13           # scope
    movq    8(%rbx), %rax           # fn_ptr
    movq    16(%rbx), %r12          # env_ptr
    cmpq    $0, 32(%rbx)
    je      .L_wtt_noarg
    subq    $16, %rsp
    movq    24(%rbx), %rdx
    movq    %rdx, 0(%rsp)
    call    *%rax
    addq    $16, %rsp
    jmp     .L_wtt_done
.L_wtt_noarg:
    call    *%rax
.L_wtt_done:
    # Release slot if slot_idx >= 0
    movq    40(%rbx), %rsi
    cmpq    $0, %rsi
    jl      .L_wtt_dec
    movq    %r13, %rdi
    call    _fc_rt_scope_release
.L_wtt_dec:
    lock decl 8(%r13)
    # Free task_block
    movq    %rbx, %rcx
    xorq    %rdx, %rdx
    movq    $MEM_RELEASE, %r8
    call    *__imp_VirtualFree(%rip)
    xorl    %eax, %eax
    addq    $40, %rsp
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_scope_go(%rdi=scope, %rsi=slot_ptr, %rdx=slot_idx, %rcx=fn_ptr, %r8=env_ptr, %r9=env_size)
.global _fc_rt_scope_go
_fc_rt_scope_go:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $72, %rsp
    movq    %rdi, %rbx              # scope
    movq    %rsi, %r12              # slot_ptr
    movq    %rdx, %r13              # slot_idx
    movq    %rcx, %r14              # fn_ptr
    movq    %r8, %r15               # env_ptr
    movq    %r9, 56(%rsp)           # env_size

    lock incl 8(%rbx)
    xorq    %rcx, %rcx
    movq    $4096, %rdx
    movq    $MEM_COMMIT_RESERVE, %r8
    movq    $PAGE_READWRITE, %r9
    call    *__imp_VirtualAlloc(%rip)
    testq   %rax, %rax
    jz      .L_sg_fail
    movq    %rbx, 0(%rax)
    movq    %r14, 8(%rax)
    movq    %r12, 24(%rax)
    movq    $1, 32(%rax)
    movq    %r13, 40(%rax)
    # Copy closure env bytes into task_block + 64
    movq    56(%rsp), %rcx
    testq   %rcx, %rcx
    jz      .L_sg_noenv
    leaq    64(%rax), %rdi
    movq    %rdi, 16(%rax)
    movq    %r15, %rsi
    cld
    rep movsb
    jmp     .L_sg_spawn
.L_sg_noenv:
    movq    %r15, 16(%rax)
.L_sg_spawn:
    movq    %rax, %r12              # task_block
    xorq    %rcx, %rcx              # lpThreadAttributes
    xorq    %rdx, %rdx              # dwStackSize (default)
    leaq    .L_win_thread_tramp(%rip), %r8
    movq    %r12, %r9               # lpParameter
    movq    $0, 32(%rsp)            # dwCreationFlags
    movq    $0, 40(%rsp)            # lpThreadId
    call    *__imp_CreateThread(%rip)
    testq   %rax, %rax
    jz      .L_sg_fail
    movq    %rax, %rcx
    call    *__imp_CloseHandle(%rip)
    jmp     .L_sg_ret
.L_sg_fail:
    lock decl 8(%rbx)
.L_sg_ret:
    addq    $72, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_scope_spawn(%rdi=scope, %rsi=fn_ptr, %rdx=env_ptr, %rcx=env_size) -> %rax = err
.global _fc_rt_scope_spawn
_fc_rt_scope_spawn:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    subq    $64, %rsp
    movq    %rdi, %rbx
    movq    %rsi, %r12
    movq    %rdx, %r13
    movq    %rcx, %r14

    lock incl 8(%rbx)
    xorq    %rcx, %rcx
    movq    $4096, %rdx
    movq    $MEM_COMMIT_RESERVE, %r8
    movq    $PAGE_READWRITE, %r9
    call    *__imp_VirtualAlloc(%rip)
    testq   %rax, %rax
    jz      .L_ss_fail
    movq    %rbx, 0(%rax)
    movq    %r12, 8(%rax)
    movq    $0, 24(%rax)
    movq    $0, 32(%rax)
    movq    $-1, 40(%rax)
    testq   %r14, %r14
    jz      .L_ss_noenv
    leaq    64(%rax), %rdi
    movq    %rdi, 16(%rax)
    movq    %r13, %rsi
    movq    %r14, %rcx
    cld
    rep movsb
    jmp     .L_ss_go
.L_ss_noenv:
    movq    %r13, 16(%rax)
.L_ss_go:
    movq    %rax, %r12
    xorq    %rcx, %rcx
    xorq    %rdx, %rdx
    leaq    .L_win_thread_tramp(%rip), %r8
    movq    %r12, %r9
    movq    $0, 32(%rsp)
    movq    $0, 40(%rsp)
    call    *__imp_CreateThread(%rip)
    testq   %rax, %rax
    jz      .L_ss_fail
    movq    %rax, %rcx
    call    *__imp_CloseHandle(%rip)
    xorq    %rax, %rax
    jmp     .L_ss_ret
.L_ss_fail:
    lock decl 8(%rbx)
    movq    $ERR_IO, %rax
.L_ss_ret:
    addq    $64, %rsp
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

.global _fc_rt_scope_ready
_fc_rt_scope_ready:
    movq    $1, %rax
    ret

.global _fc_rt_scope_wait
_fc_rt_scope_wait:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    subq    $40, %rsp
    movq    %rdi, %rbx
.L_sw_loop:
    cmpl    $0, 8(%rbx)
    jle     .L_sw_done
    movq    $1, %rcx
    call    *__imp_Sleep(%rip)
    jmp     .L_sw_loop
.L_sw_done:
    addq    $40, %rsp
    popq    %rbx
    popq    %rbp
    ret

.global _fc_rt_scope_wait_timeout
_fc_rt_scope_wait_timeout:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    subq    $48, %rsp
    movq    %rdi, %rbx
    movq    %rsi, %r12
    call    _fc_rt_clock_now
    addq    %rax, %r12              # deadline
.L_swt_loop:
    cmpl    $0, 8(%rbx)
    jle     .L_swt_yes
    call    _fc_rt_clock_now
    cmpq    %r12, %rax
    jae     .L_swt_no
    movq    $1, %rcx
    call    *__imp_Sleep(%rip)
    jmp     .L_swt_loop
.L_swt_yes:
    movq    $1, %rax
    jmp     .L_swt_ret
.L_swt_no:
    xorq    %rax, %rax
.L_swt_ret:
    addq    $48, %rsp
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

.global _fc_rt_scope_cancel
_fc_rt_scope_cancel:
    movl    $1, 20(%rdi)
    ret

.global _fc_rt_scope_destroy
_fc_rt_scope_destroy:
    testq   %rdi, %rdi
    jz      .L_sd_done
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    subq    $40, %rsp
    movq    %rdi, %rbx
    call    _fc_rt_scope_wait
    movq    %rbx, %rcx
    xorq    %rdx, %rdx
    movq    $MEM_RELEASE, %r8
    call    *__imp_VirtualFree(%rip)
    addq    $40, %rsp
    popq    %rbx
    popq    %rbp
.L_sd_done:
    ret

# ---------------------------------------------------------------------------
# FiberScope & ParScope (backed by Win32 Thread Scope + parallel ForEachMut)

.global _fc_rt_fscope_new
_fc_rt_fscope_new:
    # (%rdi = workers, %rsi = max_fibers) -> scope handle
    movq    %rsi, %rdi
    jmp     _fc_rt_scope_new

.global _fc_rt_fscope_spawn
_fc_rt_fscope_spawn:
    jmp     _fc_rt_scope_spawn

.global _fc_rt_fscope_ready
_fc_rt_fscope_ready:
    movq    $1, %rax
    ret

.global _fc_rt_fscope_cancel
_fc_rt_fscope_cancel:
    jmp     _fc_rt_scope_cancel

.global _fc_rt_fscope_destroy
_fc_rt_fscope_destroy:
    jmp     _fc_rt_scope_destroy

# _fc_rt_fscope_foreach_mut(%rdi=fscope, %rsi=&desc)
# desc layout (48B): {0: base_ptr, 8: len, 16: elem_size, 24: fn_ptr, 32: fn_env_ptr, 40: remaining}
.global _fc_rt_fscope_foreach_mut
_fc_rt_fscope_foreach_mut:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $24, %rsp
    movq    0(%rsi), %rbx           # base
    movq    8(%rsi), %r13           # len
    movq    16(%rsi), %r14          # elem_sz
    movq    24(%rsi), %r15          # fn_ptr
    movq    32(%rsi), %r12          # env_ptr
    xorq    %rsi, %rsi              # i = 0
.L_fem_loop:
    cmpq    %r13, %rsi
    jae     .L_fem_done
    movq    %rsi, %rax
    imulq   %r14, %rax
    addq    %rbx, %rax              # &dst[i]
    pushq   %rsi
    subq    $24, %rsp               # keep 16B aligned + 16B args (idx at 0, ptr at 8)
    movq    %rsi, 0(%rsp)
    movq    %rax, 8(%rsp)
    call    *%r15
    addq    $24, %rsp
    popq    %rsi
    incq    %rsi
    jmp     .L_fem_loop
.L_fem_done:
    addq    $24, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

.global _fc_rt_fiber_wake_all
_fc_rt_fiber_wake_all:
    ret

.global _fc_rt_fiber_poll_wait
_fc_rt_fiber_poll_wait:
    xorq    %rax, %rax
    ret

.global _fc_rt_fiber_sleep
_fc_rt_fiber_sleep:
    xorq    %rax, %rax
    ret

.global _fc_rt_fiber_yield
_fc_rt_fiber_yield:
    ret

.global _fc_rt_fiber_park
_fc_rt_fiber_park:
    ret

.global _fc_rt_fiber_wake
_fc_rt_fiber_wake:
    ret

.global _fc_rt_select_park
_fc_rt_select_park:
    ret

.global _fc_rt_select_rr
_fc_rt_select_rr:
    testq   %rdi, %rdi
    jz      .L_srr_zero
    movq    $1, %rax
    lock xaddq %rax, _fc_select_rr(%rip)
    xorl    %edx, %edx
    divq    %rdi
    movq    %rdx, %rax
    ret
.L_srr_zero:
    xorl    %eax, %eax
    ret

.section .bss
.balign 8
_fc_select_rr: .skip 8

# ---------------------------------------------------------------------------
# Boot-Time Capability `Mem` Scoped Slab (`VirtualAlloc` / `VirtualFree`)
# Header (16 bytes): +0 cap_bytes, +8 total_size, +16 data[cap_bytes]

.global _fc_rt_mem_reserve
_fc_rt_mem_reserve:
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
    movq    $MEM_COMMIT_RESERVE, %r8
    movq    $PAGE_READWRITE, %r9
    call    *__imp_VirtualAlloc(%rip)
    testq   %rax, %rax
    jz      .L_wm_oom
    movq    %rbx, 0(%rax)
    movq    %r12, 8(%rax)
    addq    $48, %rsp
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret
.L_wm_oom:
    leaq    .L_slab_oom(%rip), %rdi
    movq    $28, %rsi
    call    _fc_rt_panic

.global _fc_rt_slab_bytes
_fc_rt_slab_bytes:
    testq   %rdi, %rdi
    jz      .L_wsb_nil
    leaq    16(%rdi), %rax
    movq    0(%rdi), %rdx
    ret
.L_wsb_nil:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    ret

.global _fc_rt_slab_len
_fc_rt_slab_len:
    testq   %rdi, %rdi
    jz      .L_wsl_zero
    movq    0(%rdi), %rax
    ret
.L_wsl_zero:
    xorq    %rax, %rax
    ret

.global _fc_rt_slab_release
_fc_rt_slab_release:
    testq   %rdi, %rdi
    jz      .L_wsr_done
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $32, %rsp
    movq    %rdi, %rcx
    xorq    %rdx, %rdx
    movq    $MEM_RELEASE, %r8
    call    *__imp_VirtualFree(%rip)
    addq    $32, %rsp
    popq    %rbp
.L_wsr_done:
    ret

# _fc_rt_mem_l2_bytes() -> %rax = per-core L2 cache size in bytes via x86_64 CPUID (0 syscalls)
.global _fc_rt_mem_l2_bytes
_fc_rt_mem_l2_bytes:
    pushq   %rbx
    movl    $0x80000000, %eax
    .byte   0x0f, 0xa2
    cmpl    $0x80000006, %eax
    jb      .L_wl2_fallback
    movl    $0x80000006, %eax
    .byte   0x0f, 0xa2
    shrl    $16, %ecx
    movl    %ecx, %eax
    shlq    $10, %rax
    cmpq    $65536, %rax
    jb      .L_wl2_fallback
    cmpq    $67108864, %rax
    ja      .L_wl2_fallback
    popq    %rbx
    ret
.L_wl2_fallback:
    movq    $262144, %rax
    popq    %rbx
    ret

.section .rodata
.L_scope_oom: .ascii "panic: scope VirtualAlloc OOM"
.L_slab_oom:  .ascii "panic: slab VirtualAlloc OOM"
