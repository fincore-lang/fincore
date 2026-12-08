# runtime/linux_amd64/scope.s — zero-libc, zero-GC structured multicore
# concurrency over raw Linux clone(2) + futex(2) + bounded mmap(2)/munmap(2).
#
# fc_scope header layout (at base of mmap region):
#   +0:   max_tasks       (u64)
#   +8:   total_mmap_size (u64)
#   +16:  lock            (u32 spinlock: 0 = unlocked, 1 = locked)
#   +20:  active          (u32 count of running kernel threads; futex word)
#   +24:  free_count      (u32 count of available slots; futex word)
#   +28:  num_workers     (u32 parallel worker hint for ForEachMut)
#   +32:  stacks_base     (u64 pointer to slot 0 stack bottom)
#   +128: cancel_state    (16B: +0 cancelled u32, +4 rfd i32, +8 wfd i32, +12 used u32)
#   +160: free_slots[]    (u32[max_tasks] stack of free slot indices)

.text

.equ SYS_close,      3
.equ SYS_mmap,       9
.equ SYS_munmap,     11
.equ SYS_sched_yield, 24
.equ SYS_nanosleep,  35
.equ SYS_clone,      56
.equ SYS_exit,       60
.equ SYS_arch_prctl, 158
.equ SYS_futex,      202
.equ SYS_pipe2,      293

.equ ARCH_SET_FS,    0x1002
.equ O_PIPE_FLAGS,   0x80800 # O_NONBLOCK | O_CLOEXEC

.equ PROT_RW,     3
.equ MAP_ANON,    0x22
.equ CLONE_THREAD_FLAGS, 0x00010f00 # CLONE_VM|CLONE_FS|CLONE_FILES|CLONE_SIGHAND|CLONE_THREAD
.equ FUTEX_WAIT_PRIVATE, 128
.equ FUTEX_WAKE_PRIVATE, 129
.equ SLOT_STACK_SIZE,    (256 * 1024)

.equ ERR_NIL,       0
.equ ERR_ARENAFULL, 9

# internal spinlock acquire/release on 16(%rdi)
.L_scope_lock:
    movl    $1, %eax
    xchgl   %eax, 16(%rdi)
    testl   %eax, %eax
    jz      .L_sl_got
    pause
    jmp     .L_scope_lock
.L_sl_got:
    ret

.L_scope_unlock:
    movl    $0, 16(%rdi)
    ret

# _fc_rt_scope_new(%rdi = max_tasks) -> %rax = scope_ptr
.global _fc_rt_scope_new
_fc_rt_scope_new:
    pushq   %rbx
    pushq   %r12
    movq    %rdi, %rbx        # max_tasks
    testq   %rbx, %rbx
    jnz     .L_snew_nz
    movq    $1, %rbx
.L_snew_nz:
    # header_size = alignUp(160 + max_tasks * 4, 4096)
    leaq    160(,%rbx,4), %r12
    addq    $4095, %r12
    andq    $-4096, %r12
    # total_size = header_size + max_tasks * SLOT_STACK_SIZE
    movq    %rbx, %rsi
    imulq   $SLOT_STACK_SIZE, %rsi, %rsi
    addq    %r12, %rsi        # rsi = total_size
    pushq   %rsi
    movq    $SYS_mmap, %rax
    xorq    %rdi, %rdi
    movq    $PROT_RW, %rdx
    movq    $MAP_ANON, %r10
    movq    $-1, %r8
    xorq    %r9, %r9
    syscall
    popq    %rsi
    cmpq    $-4095, %rax
    jae     .L_snew_fail
    # Initialize header
    movq    %rbx, 0(%rax)     # max_tasks
    movq    %rsi, 8(%rax)     # total_mmap_size
    movl    $0, 16(%rax)      # lock
    movl    $0, 20(%rax)      # active
    movl    %ebx, 24(%rax)    # free_count = max_tasks
    movl    %ebx, 28(%rax)    # num_workers default = max_tasks
    leaq    (%rax, %r12), %rdx
    movq    %rdx, 32(%rax)    # stacks_base
    # Initialize cancel_state at +128 with non-blocking cancel pipe
    movl    $0, 128(%rax)     # cancelled = 0
    movl    $-1, 132(%rax)    # rfd = -1
    movl    $-1, 136(%rax)    # wfd = -1
    movl    $1, 140(%rax)     # used = 1
    pushq   %rax
    leaq    132(%rax), %rdi
    movq    $O_PIPE_FLAGS, %rsi
    movq    $SYS_pipe2, %rax
    syscall
    popq    %rax
    # Fill free_slots[i] = i
    xorq    %rcx, %rcx
.L_snew_fill:
    movl    %ecx, 160(%rax, %rcx, 4)
    incq    %rcx
    cmpq    %rbx, %rcx
    jb      .L_snew_fill
    popq    %r12
    popq    %rbx
    ret
.L_snew_fail:
    leaq    .L_scope_oom(%rip), %rdi
    movq    $29, %rsi
    call    _fc_rt_panic

# _fc_rt_scope_acquire(%rdi = scope, %rsi = ctx_state, %rdx = ctx_deadline,
#                      %rcx = pool_ptr, %r8 = pool_len, %r9 = elem_size)
# -> (%rax = slot_idx, %rdx = buf_ptr, %rcx = err)
.global _fc_rt_scope_acquire
_fc_rt_scope_acquire:
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $32, %rsp         # timespec[16] + elem_size[8]
    movq    %rdi, %rbx        # scope
    movq    %rsi, %r12        # ctx_state
    movq    %rdx, %r13        # ctx_deadline
    movq    %rcx, %r14        # pool_ptr
    movq    %r8,  %r15        # pool_len
    movq    %r9,  16(%rsp)    # elem_size
.L_sa_loop:
    movq    %r12, %rdi
    movq    %r13, %rsi
    call    _fc_rt_ctx_err
    testq   %rax, %rax
    jnz     .L_sa_err
    movq    %rbx, %rdi
    call    .L_scope_lock
    movl    24(%rbx), %eax    # free_count
    testl   %eax, %eax
    jnz     .L_sa_pop
    movq    %rbx, %rdi
    call    .L_scope_unlock
    # Wait up to 2ms on futex(&free_count, 0) so cancellation is prompt
    movq    $0, 0(%rsp)
    movq    $2000000, 8(%rsp)
    movq    $SYS_futex, %rax
    leaq    24(%rbx), %rdi
    movq    $FUTEX_WAIT_PRIVATE, %rsi
    xorq    %rdx, %rdx
    movq    %rsp, %r10
    xorq    %r8, %r8
    xorq    %r9, %r9
    syscall
    jmp     .L_sa_loop
.L_sa_pop:
    decl    %eax
    movl    %eax, 24(%rbx)
    movl    160(%rbx, %rax, 4), %edx  # slot_idx
    pushq   %rdx
    movq    %rbx, %rdi
    call    .L_scope_unlock
    popq    %rax              # slot_idx (u64)
    cmpq    %r15, %rax
    jae     .L_sa_pool_small
    movq    16(%rsp), %rcx    # elem_size
    imulq   %rax, %rcx
    leaq    (%r14, %rcx), %rdx # buf_ptr = pool_ptr + slot_idx * elem_size
    xorq    %rcx, %rcx        # err = nil
    jmp     .L_sa_ret
.L_sa_pool_small:
    movq    %rbx, %rdi
    movq    %rax, %rsi
    call    _fc_rt_scope_release
    movq    $ERR_ARENAFULL, %rax
.L_sa_err:
    movq    %rax, %rcx
    xorq    %rax, %rax
    xorq    %rdx, %rdx
.L_sa_ret:
    addq    $32, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    ret

# _fc_rt_scope_release(%rdi = scope, %rsi = slot_idx)
.global _fc_rt_scope_release
_fc_rt_scope_release:
    pushq   %rbx
    pushq   %r12
    movq    %rdi, %rbx
    movq    %rsi, %r12
    call    .L_scope_lock
    movl    24(%rbx), %eax
    movl    %r12d, 160(%rbx, %rax, 4)
    incl    %eax
    movl    %eax, 24(%rbx)
    movq    %rbx, %rdi
    call    .L_scope_unlock
    movq    $SYS_futex, %rax
    leaq    24(%rbx), %rdi
    movq    $FUTEX_WAKE_PRIVATE, %rsi
    movq    $1, %rdx
    syscall
    popq    %r12
    popq    %rbx
    ret

# _fc_rt_scope_wait(%rdi = scope)
.global _fc_rt_scope_wait
_fc_rt_scope_wait:
    testq   %rdi, %rdi
    jz      .L_sw_done
    pushq   %rbx
    movq    %rdi, %rbx
.L_sw_loop:
    movl    20(%rbx), %edx    # cur active
    testl   %edx, %edx
    jz      .L_sw_ok
    movq    $SYS_futex, %rax
    leaq    20(%rbx), %rdi
    movq    $FUTEX_WAIT_PRIVATE, %rsi
    xorq    %r10, %r10        # no timeout
    xorq    %r8, %r8
    xorq    %r9, %r9
    syscall
    jmp     .L_sw_loop
.L_sw_ok:
    popq    %rbx
.L_sw_done:
    ret

# _fc_rt_scope_wait_timeout(%rdi = scope, %rsi = dur_ns) -> %rax (1 = idle, 0 = timed out)
.global _fc_rt_scope_wait_timeout
_fc_rt_scope_wait_timeout:
    testq   %rdi, %rdi
    jz      .L_swt_idle
    pushq   %rbx
    pushq   %r12
    subq    $24, %rsp         # timespec[16]
    movq    %rdi, %rbx
    movq    %rsi, %r12
    call    _fc_rt_clock_now
    addq    %rax, %r12        # deadline = now + dur_ns
.L_swt_loop:
    movl    20(%rbx), %edx
    testl   %edx, %edx
    jz      .L_swt_done_1
    pushq   %rdx
    call    _fc_rt_clock_now
    popq    %rdx
    movq    %r12, %rcx
    subq    %rax, %rcx
    jle     .L_swt_done_0
    # Convert rem_ns (%rcx) to struct timespec (sec, nsec)
    movq    %rcx, %rax
    xorq    %rdx, %rdx
    movq    $1000000000, %r8
    divq    %r8
    movq    %rax, 0(%rsp)
    movq    %rdx, 8(%rsp)
    movl    20(%rbx), %edx
    testl   %edx, %edx
    jz      .L_swt_done_1
    movq    $SYS_futex, %rax
    leaq    20(%rbx), %rdi
    movq    $FUTEX_WAIT_PRIVATE, %rsi
    movq    %rsp, %r10
    xorq    %r8, %r8
    xorq    %r9, %r9
    syscall
    jmp     .L_swt_loop
.L_swt_done_1:
    movq    $1, %rax
    jmp     .L_swt_ret
.L_swt_done_0:
    xorq    %rax, %rax
.L_swt_ret:
    addq    $24, %rsp
    popq    %r12
    popq    %rbx
    ret
.L_swt_idle:
    movq    $1, %rax
    ret

# _fc_rt_scope_cancel(%rdi = scope)
.global _fc_rt_scope_cancel
_fc_rt_scope_cancel:
    testq   %rdi, %rdi
    jz      .L_sc_done
    leaq    128(%rdi), %rdi   # &scope->cancel_state
    jmp     _fc_rt_ctx_cancel_state
.L_sc_done:
    ret

# _fc_rt_scope_destroy(%rdi = scope) — waits, closes cancel pipe, then munmaps!
.global _fc_rt_scope_destroy
_fc_rt_scope_destroy:
    testq   %rdi, %rdi
    jz      .L_sd_done
    pushq   %rbx
    movq    %rdi, %rbx
    call    _fc_rt_scope_wait
    # Close cancel pipe fds if still open
    movl    132(%rbx), %edi
    cmpl    $0, %edi
    jl      .L_sd_no_rfd
    movslq  %edi, %rdi
    movq    $SYS_close, %rax
    syscall
.L_sd_no_rfd:
    movl    $-1, %eax
    xchgl   %eax, 136(%rbx)
    cmpl    $0, %eax
    jl      .L_sd_no_wfd
    movslq  %eax, %rdi
    movq    $SYS_close, %rax
    syscall
.L_sd_no_wfd:
    movq    8(%rbx), %rsi     # total_mmap_size
    movq    %rbx, %rdi
    movq    $SYS_munmap, %rax
    syscall
    popq    %rbx
.L_sd_done:
    ret

# _fc_rt_scope_ready(%rdi = scope, %rsi = ctx_state, %rdx = ctx_deadline) -> %rax = err
.global _fc_rt_scope_ready
_fc_rt_scope_ready:
    testq   %rdi, %rdi
    jz      .L_sr_ok
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    subq    $24, %rsp
    movq    %rdi, %rbx
    movq    %rsi, %r12
    movq    %rdx, %r13
.L_sr_loop:
    leaq    128(%rbx), %rdi
    xorq    %rsi, %rsi
    call    _fc_rt_ctx_err
    testq   %rax, %rax
    jnz     .L_sr_ret
    movq    %r12, %rdi
    movq    %r13, %rsi
    call    _fc_rt_ctx_err
    testq   %rax, %rax
    jnz     .L_sr_ret
    movl    24(%rbx), %eax
    testl   %eax, %eax
    jnz     .L_sr_th_ok
    movq    $0, 0(%rsp)
    movq    $5000000, 8(%rsp)
    movq    $SYS_futex, %rax
    leaq    24(%rbx), %rdi
    movq    $FUTEX_WAIT_PRIVATE, %rsi
    xorq    %rdx, %rdx
    movq    %rsp, %r10
    xorq    %r8, %r8
    xorq    %r9, %r9
    syscall
    jmp     .L_sr_loop
.L_sr_th_ok:
    xorq    %rax, %rax
.L_sr_ret:
    addq    $24, %rsp
    popq    %r13
    popq    %r12
    popq    %rbx
    ret
.L_sr_ok:
    xorq    %rax, %rax
    ret

# _fc_rt_scope_spawn(%rdi = scope, %rsi = ctx_state, %rdx = ctx_deadline,
#                    %rcx = fn_ptr, %r8 = env_ptr, %r9 = env_sz) -> %rax = err
.global _fc_rt_scope_spawn
_fc_rt_scope_spawn:
    testq   %rdi, %rdi
    jz      .L_ssp_ok
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    subq    $48, %rsp
    movq    %rdi, %rbx          # scope
    movq    %rcx, 0(%rsp)       # fn_ptr
    movq    %r8,  8(%rsp)       # env_ptr
    movq    %r9,  16(%rsp)      # env_sz
    movq    %rsi, 24(%rsp)      # ctx_state
    movq    %rdx, 32(%rsp)      # ctx_deadline
    # Acquire a free thread slot (passing pool=0, pool_len=max_tasks, stride=0)
    xorq    %rcx, %rcx
    movq    0(%rbx), %r8
    xorq    %r9, %r9
    call    _fc_rt_scope_acquire
    # returns %rax = slot_idx, %rdx = buf_ptr, %rcx = err
    testq   %rcx, %rcx
    jnz     .L_ssp_err
    movq    %rax, %r12          # slot_idx
    lock incl 20(%rbx)          # active++
    # Compute slot_bottom = stacks_base + slot_idx * SLOT_STACK_SIZE (holds 104B per-thread TLS)
    movq    %r12, %r14
    imulq   $SLOT_STACK_SIZE, %r14, %r14
    addq    32(%rbx), %r14      # r14 = slot_bottom (TLS base)
    movq    %r14, 0(%r14)       # tls->self = slot_bottom
    movq    24(%rsp), %rax      # inherited ctx_state
    testq   %rax, %rax
    jnz     .L_ssp_has_cs
    leaq    128(%rbx), %rax     # default to &scope->cancel_state
.L_ssp_has_cs:
    movq    %rax, 88(%r14)      # tls->ambient_state
    movq    32(%rsp), %rax
    movq    %rax, 96(%r14)      # tls->ambient_deadline
    movq    $1, _fc_fiber_runtime_active(%rip)
    leaq    SLOT_STACK_SIZE(%r14), %rax # child stack top
    movq    8(%rsp), %r8        # env_ptr
    movq    16(%rsp), %r9       # env_sz
    xorq    %r13, %r13
    testq   %r8, %r8
    jz      .L_ssp_no_env
    testq   %r9, %r9
    jz      .L_ssp_no_env
    movq    %r9, %r10
    addq    $15, %r10
    andq    $-16, %r10
    subq    %r10, %rax
    movq    %rax, %r13
    pushq   %rax
    movq    %r13, %rdi
    movq    %r8, %rsi
    movq    %r9, %rdx
    call    _fc_rt_memcpy
    popq    %rax
.L_ssp_no_env:
    subq    $48, %rax
    movq    0(%rsp), %rcx
    movq    %rcx, 0(%rax)       # fn_ptr
    movq    %r13, 8(%rax)       # env_ptr
    movq    %rbx, 16(%rax)      # scope
    movq    %r12, 24(%rax)      # slot_idx
    movq    %r14, 32(%rax)      # tls_base
    movq    %rax, %rsi
    movq    $CLONE_THREAD_FLAGS, %rdi
    xorq    %rdx, %rdx
    xorq    %r10, %r10
    xorq    %r8, %r8
    movq    $SYS_clone, %rax
    syscall
    testq   %rax, %rax
    jz      .L_ssp_child
    jg      .L_ssp_th_ok
    lock decl 20(%rbx)
    movq    %rbx, %rdi
    movq    %r12, %rsi
    call    _fc_rt_scope_release
.L_ssp_th_ok:
    xorq    %rax, %rax
    jmp     .L_ssp_ret
.L_ssp_err:
    movq    %rcx, %rax
.L_ssp_ret:
    addq    $48, %rsp
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    ret
.L_ssp_ok:
    xorq    %rax, %rax
    ret
.L_ssp_child:
    xorq    %rbp, %rbp
    movq    32(%rsp), %rsi      # tls_base
    movq    $ARCH_SET_FS, %rdi
    movq    $SYS_arch_prctl, %rax
    syscall
    movq    0(%rsp),  %rax      # fn_ptr
    movq    8(%rsp),  %r12      # env_ptr
    movq    16(%rsp), %rbx      # scope
    movq    24(%rsp), %r13      # slot_idx
    addq    $48, %rsp
    call    *%rax
    # IMPORTANT: Never touch (%rsp) after releasing slot_idx — the parent may
    # immediately reuse this slot's stack for a newly cloned thread!
.L_ce_lock:
    movl    $1, %eax
    xchgl   %eax, 16(%rbx)
    testl   %eax, %eax
    jz      .L_ce_locked
    pause
    jmp     .L_ce_lock
.L_ce_locked:
    movl    24(%rbx), %eax
    movl    %r13d, 160(%rbx, %rax, 4)
    incl    %eax
    movl    %eax, 24(%rbx)
    movl    $0, 16(%rbx)      # unlock (stack of slot_idx may now be reused immediately!)
    movq    $SYS_futex, %rax
    leaq    24(%rbx), %rdi
    movq    $FUTEX_WAKE_PRIVATE, %rsi
    movq    $1, %rdx
    syscall
    lock decl 20(%rbx)
    jnz     .L_child_exit
    movq    $SYS_futex, %rax
    leaq    20(%rbx), %rdi
    movq    $FUTEX_WAKE_PRIVATE, %rsi
    movq    $0x7fffffff, %rdx
    syscall
.L_child_exit:
    xorq    %rdi, %rdi
    movq    $SYS_exit, %rax   # exit ONLY this thread!
    syscall

# ---------------------------------------------------------------------------
# ParScope & Compat FiberScope Entry Points (backed by bounded OS Thread Scope)
# For 100K+ cooperative fibers on Linux/Windows/AVR, use pure-FinCore `std/fiber`!

.global _fc_rt_fscope_new
_fc_rt_fscope_new:
    # (%rdi = workers, %rsi = max_tasks) -> scope_ptr
    pushq   %rbx
    movq    %rdi, %rbx          # workers
    movq    %rsi, %rdi          # max_tasks
    call    _fc_rt_scope_new
    testq   %rbx, %rbx
    jnz     .L_fsn_w_ok
    movq    $1, %rbx
.L_fsn_w_ok:
    movl    %ebx, 28(%rax)      # num_workers hint for ForEachMut
    popq    %rbx
    ret

# _fc_rt_fscope_foreach_mut(%rdi = scope, %rsi = desc_ptr)
# Multi-core parallel ForEachMut over bounded OS worker threads!
# desc layout (48B): {+0 base, +8 len, +16 elem_sz, +24 fn_ptr, +32 fn_env, +40 remaining u32}
.global _fc_rt_fscope_foreach_mut
_fc_rt_fscope_foreach_mut:
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $32, %rsp           # 0(%rsp)=desc, 8(%rsp)=lo, 16(%rsp)=hi
    movq    %rdi, %rbx          # scope
    movq    %rsi, %r12          # desc
    movq    8(%r12), %r13       # len
    testq   %r13, %r13
    jz      .L_fem_done

    # chunks = min(len, max(1, num_workers), max(1, max_tasks))
    movl    28(%rbx), %eax
    testq   %rax, %rax
    jnz     .L_fem_w_ok
    movq    $1, %rax
.L_fem_w_ok:
    movq    0(%rbx), %rcx
    testq   %rcx, %rcx
    jnz     .L_fem_m_ok
    movq    $1, %rcx
.L_fem_m_ok:
    cmpq    %rcx, %rax
    jbe     .L_fem_c1
    movq    %rcx, %rax
.L_fem_c1:
    cmpq    %r13, %rax
    jbe     .L_fem_c2
    movq    %r13, %rax
.L_fem_c2:
    movq    %rax, %r14          # chunks (>= 1)

    leal    -1(%r14d), %ecx
    movl    %ecx, 40(%r12)      # remaining = chunks - 1
    testl   %ecx, %ecx
    jz      .L_fem_run_chunk0

    movq    $1, %r15
.L_fem_spawn_loop:
    cmpq    %r14, %r15
    jae     .L_fem_run_chunk0
    movq    %r15, %rax
    mulq    %r13
    divq    %r14
    movq    %rax, 8(%rsp)       # lo
    leaq    1(%r15), %rax
    mulq    %r13
    divq    %r14
    movq    %rax, 16(%rsp)      # hi
    movq    %r12, 0(%rsp)       # desc
    movq    %rbx, %rdi
    xorq    %rsi, %rsi
    xorq    %rdx, %rdx
    leaq    .L_fem_worker(%rip), %rcx
    movq    %rsp, %r8
    movq    $24, %r9
    call    _fc_rt_scope_spawn
    incq    %r15
    jmp     .L_fem_spawn_loop

.L_fem_run_chunk0:
    movq    %r13, %rax
    xorq    %rdx, %rdx
    divq    %r14
    movq    %r12, %rdi
    xorq    %rsi, %rsi
    movq    %rax, %rdx
    call    .L_fem_exec_range

.L_fem_wait:
    movl    40(%r12), %edx
    testl   %edx, %edx
    jz      .L_fem_done
    movq    $SYS_futex, %rax
    leaq    40(%r12), %rdi
    movq    $FUTEX_WAIT_PRIVATE, %rsi
    xorq    %r10, %r10
    xorq    %r8, %r8
    xorq    %r9, %r9
    syscall
    jmp     .L_fem_wait

.L_fem_done:
    addq    $32, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    ret

.L_fem_worker:
    pushq   %rbx
    movq    0(%r12), %rbx       # desc
    movq    8(%r12), %rsi       # lo
    movq    16(%r12), %rdx      # hi
    movq    %rbx, %rdi
    call    .L_fem_exec_range
    lock decl 40(%rbx)
    jnz     .L_fem_w_done
    movq    $SYS_futex, %rax
    leaq    40(%rbx), %rdi
    movq    $FUTEX_WAKE_PRIVATE, %rsi
    movq    $0x7fffffff, %rdx
    syscall
.L_fem_w_done:
    popq    %rbx
    ret

.L_fem_exec_range:
    pushq   %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $24, %rsp
    movq    %rdi, %rbx
    movq    %rsi, %r13          # i = lo
    movq    %rdx, %r14          # hi
    movq    16(%rbx), %r15      # elem_size
    movq    %r13, %rax
    imulq   %r15, %rax
    addq    0(%rbx), %rax
    movq    %rax, %rbp          # &dst[lo]
.L_fem_er_loop:
    cmpq    %r14, %r13
    jae     .L_fem_er_done
    movq    %r13, 0(%rsp)
    movq    %rbp, 8(%rsp)
    movq    32(%rbx), %r12
    movq    24(%rbx), %rax
    call    *%rax
    incq    %r13
    addq    %r15, %rbp
    jmp     .L_fem_er_loop
.L_fem_er_done:
    addq    $24, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# Cooperative thread yield / park / wake / select helpers
.global _fc_rt_fiber_yield
_fc_rt_fiber_yield:
    movq    $SYS_sched_yield, %rax
    syscall
    ret

# _fc_rt_fiber_park(%rdi = flag_ptr *u8, %rsi = dur_ns u64)
.global _fc_rt_fiber_park
_fc_rt_fiber_park:
    testq   %rdi, %rdi
    jz      .L_fp_ret
    movzbl  0(%rdi), %eax
    testl   %eax, %eax
    jnz     .L_fp_ret
    pushq   %rbx
    pushq   %r12
    subq    $24, %rsp
    movq    %rdi, %rbx          # flag_ptr
    movq    %rsi, %r12          # dur_ns (0 = wait until flag != 0)
    testq   %r12, %r12
    jz      .L_fp_loop
    call    _fc_rt_clock_now
    addq    %rax, %r12          # deadline_ns
.L_fp_loop:
    movzbl  0(%rbx), %eax
    testl   %eax, %eax
    jnz     .L_fp_done
    movq    $0, 0(%rsp)
    movq    $50000, 8(%rsp)     # 50us sleep
    movq    $SYS_nanosleep, %rax
    movq    %rsp, %rdi
    xorq    %rsi, %rsi
    syscall
    testq   %r12, %r12
    jz      .L_fp_loop
    call    _fc_rt_clock_now
    cmpq    %r12, %rax
    jb      .L_fp_loop
.L_fp_done:
    addq    $24, %rsp
    popq    %r12
    popq    %rbx
.L_fp_ret:
    ret

.global _fc_rt_fiber_wake
_fc_rt_fiber_wake:
    ret

.global _fc_rt_select_park
_fc_rt_select_park:
    movq    $SYS_sched_yield, %rax
    syscall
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
.text

# ---------------------------------------------------------------------------
# Boot-Time Capability `Mem` Scoped Slab (`mem.Reserve(cap)` -> `munmap`)
# Header (16 bytes, 16-byte aligned data starts at +16):
#   +0: cap_bytes       (u64)
#   +8: total_mmap_size (u64)
#   +16: data[cap_bytes]

.global _fc_rt_mem_reserve
_fc_rt_mem_reserve:
    pushq   %rbx
    movq    %rdi, %rbx          # cap_bytes
    leaq    16(%rbx), %rsi
    addq    $4095, %rsi
    andq    $-4096, %rsi        # total_mmap_size = alignUp(16 + cap, 4096)
    pushq   %rsi
    movq    $SYS_mmap, %rax
    xorq    %rdi, %rdi
    movq    $PROT_RW, %rdx
    movq    $MAP_ANON, %r10
    movq    $-1, %r8
    xorq    %r9, %r9
    syscall
    popq    %rsi
    cmpq    $-4095, %rax
    jae     .L_mres_fail
    movq    %rbx, 0(%rax)       # cap_bytes
    movq    %rsi, 8(%rax)       # total_mmap_size
    popq    %rbx
    ret
.L_mres_fail:
    leaq    .L_slab_oom(%rip), %rdi
    movq    $24, %rsi
    call    _fc_rt_panic

.global _fc_rt_slab_bytes
_fc_rt_slab_bytes:
    testq   %rdi, %rdi
    jz      .L_sb_nil
    leaq    16(%rdi), %rax
    movq    0(%rdi), %rdx
    ret
.L_sb_nil:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    ret

.global _fc_rt_slab_len
_fc_rt_slab_len:
    testq   %rdi, %rdi
    jz      .L_sl_zero
    movq    0(%rdi), %rax
    ret
.L_sl_zero:
    xorq    %rax, %rax
    ret

.global _fc_rt_slab_release
_fc_rt_slab_release:
    testq   %rdi, %rdi
    jz      .L_sr_done
    movq    8(%rdi), %rsi       # total_mmap_size
    movq    $SYS_munmap, %rax
    syscall
.L_sr_done:
    ret

# _fc_rt_mem_l2_bytes() -> %rax = per-core L2 cache size in bytes via x86_64 CPUID (0 syscalls)
.global _fc_rt_mem_l2_bytes
_fc_rt_mem_l2_bytes:
    pushq   %rbx
    movl    $0x80000000, %eax
    .byte   0x0f, 0xa2
    cmpl    $0x80000006, %eax
    jb      .L_l2_fallback
    movl    $0x80000006, %eax
    .byte   0x0f, 0xa2
    shrl    $16, %ecx           # L2 size in KiB (Intel SDM & AMD APM)
    movl    %ecx, %eax          # zero-extend to %rax
    shlq    $10, %rax           # convert KiB -> bytes
    cmpq    $65536, %rax
    jb      .L_l2_fallback
    cmpq    $67108864, %rax
    ja      .L_l2_fallback
    popq    %rbx
    ret
.L_l2_fallback:
    movq    $262144, %rax       # safe 256 KiB x86_64 baseline
    popq    %rbx
    ret

.section .rodata
.L_scope_oom: .ascii "panic: scope mmap failed\n"
.L_slab_oom:  .ascii "panic: slab mmap failed\n"
