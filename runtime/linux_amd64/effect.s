# runtime/linux_amd64/effect.s — zero-libc, zero-GC one-shot delimited
# continuation runtime for FinCore v0.3 algebraic effects.
#
# Provides bounded stack switching (64 KiB stacks in a fixed thread-safe pool)
# for non-tail-resumptive and abortive effect handlers, with deterministic
# LIFO defer/scope unwinding on abort.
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

    # Acquire a free 64 KiB stack slot from bounded pool (lock-free xchg scan)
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

    # Save parent %rsp (6 callee-saved regs sit directly at (%rsp))
    movq    %rsp, 0(%rbx)

    # Switch to top of child stack (16-byte aligned)
    addq    $CONT_STACK_SIZE, %rax
    movq    %rax, %rsp

    # Keep %rsp 16-byte aligned and save cont pointer at 0(%rsp)
    subq    $16, %rsp
    movq    %rbx, 0(%rsp)

    # Invoke body_fn() with body_env in %r12
    xorq    %rbp, %rbp
    movq    72(%rbx), %r12
    movq    64(%rbx), %rax
    call    *%rax

    # Body returned (either normally OR after unwinding on abort!)
    movq    0(%rsp), %rbx       # restore cont pointer
    movq    $CONT_DONE, 16(%rbx)
    movq    $0, 24(%rbx)

    # Release bounded stack slot (before switching back, slot memory no longer needed after next insns)
    movq    56(%rbx), %rcx
    leaq    _fc_cont_pool_used(%rip), %r8
    # Switch back to parent stack first so no thread reuses our active stack!
    movq    0(%rbx), %rsp
    movb    $0, (%r8, %rcx)

    xorq    %rax, %rax          # return 0 = DONE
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
    # If already unwinding, immediately return 1 (abort) without suspending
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

    # Switch back to parent stack and return op_idx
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

    # Save current parent %rsp and mark running
    movq    %rsp, 0(%rdi)
    movq    $CONT_RUNNING, 16(%rdi)

    # Switch to child stack and return 0 (resumed normally) from _fc_rt_cont_yield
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
# Unwinds a suspended continuation by resuming it with abort=1 so every active
# defer and scope barrier on the child stack runs in exact LIFO order!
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

    # Resume child with %rax = 1 (abort); child unwinds all defers/scopes and
    # returns through _fc_rt_cont_start's trampoline back to our parent_rsp!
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
# Runs a one-shot delimited continuation on a caller-provided stack (e.g. from std/fiber's mmap slab).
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

    # Save parent %rsp (6 callee-saved regs sit directly at (%rsp))
    movq    %rsp, 0(%rbx)

    # Switch to caller-provided stack_top (16-byte aligned) and save cont at 0(%rsp)
    movq    %rsi, %rsp
    andq    $-16, %rsp
    subq    $16, %rsp
    movq    %rbx, 0(%rsp)

    # Invoke body_fn() with body_env in %r12
    xorq    %rbp, %rbp
    movq    72(%rbx), %r12
    movq    64(%rbx), %rax
    call    *%rax

    # Body returned (normally or after abort unwind)
    movq    0(%rsp), %rbx
    movq    $CONT_DONE, 16(%rbx)
    movq    $0, 24(%rbx)

    # Switch back to parent stack and return 0 (DONE)
    movq    0(%rbx), %rsp
    xorq    %rax, %rax
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbp
    popq    %rbx
    ret

# _fc_rt_os_thread_spawn(%rdi = stack_top, %rsi = entry_fn, %rdx = arg) -> %rax = Thread handle (tidAddr) or 0
# Uses CLONE_PARENT_SETTID|CLONE_CHILD_CLEARTID so the kernel atomically writes the child TID
# before returning to parent and zeroes *tidAddr + FUTEX_WAKE only AFTER child thread exit.
.global _fc_rt_os_thread_spawn
_fc_rt_os_thread_spawn:
    movq    %rdi, %r9
    andq    $-16, %r9
    subq    $32, %r9
    movq    %rsi, 0(%r9)        # child entry_fn
    movq    %rdx, 8(%r9)        # child arg
    movl    $1, 16(%r9)         # non-zero sentinel until kernel clears on thread exit
    movl    $0, 20(%r9)
    leaq    16(%r9), %r10       # tidAddr (preserved across syscall!)

    movq    $56, %rax           # SYS_clone
    movq    $0x00310f00, %rdi   # CLONE_VM|CLONE_FS|CLONE_FILES|CLONE_SIGHAND|CLONE_THREAD|CLONE_PARENT_SETTID|CLONE_CHILD_CLEARTID
    movq    %r9, %rsi           # child_stack (16-byte aligned)
    movq    %r10, %rdx          # parent_tid = tidAddr
    # %r10 = child_tid = tidAddr
    xorq    %r8, %r8            # tls
    syscall
    testq   %rax, %rax
    js      .L_ots_fail
    jnz     .L_ots_parent

    # Child thread: pop entry_fn & arg, call entry_fn(arg), then SYS_exit(0)
    popq    %rax                # entry_fn
    popq    %rdi                # arg
    xorq    %rbp, %rbp
    call    *%rax
    movq    $60, %rax           # SYS_exit (kernel clears *tidAddr = 0 + FUTEX_WAKE!)
    xorq    %rdi, %rdi
    syscall

.L_ots_parent:
    movq    %r10, %rax          # return non-zero tidAddr as linear Thread handle
    ret

.L_ots_fail:
    xorq    %rax, %rax          # return 0 (invalid Thread handle)
    ret

# _fc_rt_os_thread_join(%rdi = Thread handle / tidAddr)
# Blocks via SYS_futex(FUTEX_WAIT) until the kernel clears *tidAddr == 0 upon thread exit.
.global _fc_rt_os_thread_join
_fc_rt_os_thread_join:
    testq   %rdi, %rdi
    jz      .L_otj_done
.L_otj_loop:
    movl    0(%rdi), %edx
    testl   %edx, %edx
    jz      .L_otj_done
    movq    $202, %rax          # SYS_futex
    xorq    %rsi, %rsi          # FUTEX_WAIT (0)
    xorq    %r10, %r10          # timeout = NULL
    xorq    %r8, %r8
    xorq    %r9, %r9
    syscall
    jmp     .L_otj_loop
.L_otj_done:
    ret

# _fc_rt_memmap_alloc(%rdi = size_bytes) -> (%rax = MemMap handle, %rdx = errID)
# Fallible anonymous mmap with 16-byte header [0]=size_bytes, [8]=total_mmap_size, [16..]=zeroed payload.
.global _fc_rt_memmap_alloc
_fc_rt_memmap_alloc:
    testq   %rdi, %rdi
    jz      .L_mma_fail
    pushq   %rbx
    movq    %rdi, %rbx          # size_bytes
    leaq    16(%rbx), %rsi
    addq    $4095, %rsi
    andq    $-4096, %rsi        # total_mmap_size
    pushq   %rsi
    movq    $9, %rax            # SYS_mmap
    xorq    %rdi, %rdi
    movq    $3, %rdx            # PROT_READ|PROT_WRITE
    movq    $0x22, %r10         # MAP_PRIVATE|MAP_ANONYMOUS
    movq    $-1, %r8
    xorq    %r9, %r9
    syscall
    popq    %rsi
    cmpq    $-4095, %rax
    jae     .L_mma_fail_pop
    movq    %rbx, 0(%rax)       # payload size
    movq    %rsi, 8(%rax)       # total mmap size
    xorq    %rdx, %rdx          # err = nil
    popq    %rbx
    ret
.L_mma_fail_pop:
    popq    %rbx
.L_mma_fail:
    xorq    %rax, %rax
    movq    $9, %rdx            # ErrArenaFull (9)
    ret

# _fc_rt_memmap_free(%rdi = MemMap handle)
.global _fc_rt_memmap_free
_fc_rt_memmap_free:
    testq   %rdi, %rdi
    jz      .L_mmf_done
    movq    8(%rdi), %rsi       # total_mmap_size
    movq    $11, %rax           # SYS_munmap
    syscall
.L_mmf_done:
    ret

# _fc_rt_memmap_bytes(%rdi = MemMap handle) -> (%rax = ptr, %rdx = len)
.global _fc_rt_memmap_bytes
_fc_rt_memmap_bytes:
    testq   %rdi, %rdi
    jz      .L_mmb_nil
    leaq    16(%rdi), %rax
    movq    0(%rdi), %rdx
    ret
.L_mmb_nil:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    ret

# _fc_rt_memmap_len(%rdi = MemMap handle) -> %rax = len
.global _fc_rt_memmap_len
_fc_rt_memmap_len:
    testq   %rdi, %rdi
    jz      .L_mml_zero
    movq    0(%rdi), %rax
    ret
.L_mml_zero:
    xorq    %rax, %rax
    ret

# Active fiber continuation table helpers (lock-free TSO lookup by %rsp range).
# Each of 64 entries is 24 bytes: [0]=stack_lo (0=free, 1=claiming, >1=active), [8]=stack_hi, [16]=cont_ptr.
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

# .L_ac_find(%r11 = rsp) -> %rax = cont_ptr (or 0). Preserves %rdi, %rsi, %rdx.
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

# _fc_rt_cont_start_on_typed(%rdi=cont, %rsi=stack_lo, %rdx=stack_hi, %rcx=body_fn, %r8=body_env, %r9=tag) -> %rax = op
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
    movq    %rsi, 48(%rbx)      # stack_lo
    movq    %rdx, 56(%rbx)      # stack_hi
    movq    %rcx, 64(%rbx)      # body_fn
    movq    %r8, 72(%rbx)       # body_env
    movq    %r9, 80(%rbx)       # tag
    movq    $-1, 88(%rbx)       # active_slot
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

# _fc_rt_cont_resume_val(%rdi=cont, %rsi=resume_val) -> %rax = next_op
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
    movq    %rsi, %r12          # preserve resume_val across .L_ac_acquire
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

# _fc_rt_cont_yield_cur(%rdi=op, %rsi=arg0, %rdx=arg1) -> %rax = resume_val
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
    movq    %rdi, %r12          # save op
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

# _fc_rt_cont_tag() -> %rax = active continuation tag (or 0 if on host stack)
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

# _fc_rt_clone_closure(%rdi=dst_ptr, %rsi=dst_len, %rdx=env_ptr) -> (%rax=new_env_ptr, %rdx=ok)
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

# _fc_rt_os_thread_spawn_typed(%rdi=stack_top, %rsi=entry_fn, %rdx=sys_ev, %rcx=ctx_ptr) -> %rax = Thread handle
.global _fc_rt_os_thread_spawn_typed
_fc_rt_os_thread_spawn_typed:
    movq    %rdi, %r9
    andq    $-16, %r9
    subq    $48, %r9
    movq    %rsi, 0(%r9)        # entry_fn
    movq    $0, 8(%r9)          # alignment padding
    movq    %rdx, 16(%r9)       # arg0: sys_ev (+16(%rbp) in FinCore ABI)
    movq    %rcx, 24(%r9)       # arg1: ctx_ptr (+24(%rbp) in FinCore ABI)
    movl    $1, 32(%r9)         # tid sentinel
    movl    $0, 36(%r9)
    leaq    32(%r9), %r10       # tidAddr

    movq    $56, %rax           # SYS_clone
    movq    $0x00310f00, %rdi   # CLONE_VM|CLONE_FS|CLONE_FILES|CLONE_SIGHAND|CLONE_THREAD|CLONE_PARENT_SETTID|CLONE_CHILD_CLEARTID
    movq    %r9, %rsi           # child_stack
    movq    %r10, %rdx          # parent_tid
    xorq    %r8, %r8            # tls
    syscall
    testq   %rax, %rax
    js      .L_otst_fail
    jnz     .L_otst_parent

    movq    0(%rsp), %rax       # entry_fn
    addq    $16, %rsp           # %rsp now 16-byte aligned with 0(%rsp)=sys_ev, 8(%rsp)=ctx_ptr
    xorq    %r12, %r12
    xorq    %rbp, %rbp
    call    *%rax
    movq    $60, %rax           # SYS_exit(0)
    xorq    %rdi, %rdi
    syscall
.L_otst_parent:
    movq    %r10, %rax
    ret
.L_otst_fail:
    xorq    %rax, %rax
    ret

# _fc_rt_hot_apply_patch(%rdi = sys_ev, %rsi = data_ptr, %rdx = data_len) -> %rax = num_patched or -1
.global _fc_rt_hot_apply_patch
_fc_rt_hot_apply_patch:
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    movq    %rsi, %r12          # data_ptr
    movq    %rdx, %r13          # data_len
    cmpq    $24, %r13
    jb      .L_hap_fail
    cmpl    $0x50484346, 0(%r12)
    jne     .L_hap_fail
    movl    8(%r12), %eax       # codeSz
    movl    12(%r12), %ecx      # roSz
    movl    16(%r12), %r14d     # nRels
    movl    20(%r12), %r15d     # nExps
    movq    %r14, %r8
    addq    %r15, %r8
    shlq    $4, %r8
    leaq    24(%rax,%rcx), %r9
    addq    %r8, %r9
    cmpq    %r9, %r13
    jb      .L_hap_fail

    # roBase = align4k(codeSz), min 4096; mapSz = roBase + align4k(roSz)
    movq    %rax, %rbx
    addq    $4095, %rbx
    andq    $-4096, %rbx
    testq   %rbx, %rbx
    jnz     .L_hap_ro_ok
    movq    $4096, %rbx
.L_hap_ro_ok:
    movq    %rcx, %rsi
    addq    $4095, %rsi
    andq    $-4096, %rsi
    addq    %rbx, %rsi          # mapSz
    pushq   %rax                # save codeSz
    pushq   %rcx                # save roSz
    movq    $9, %rax            # SYS_mmap
    movq    $0x20000000, %rdi   # hint
    movq    $7, %rdx            # PROT_READ|PROT_WRITE|PROT_EXEC
    movq    $0x22, %r10         # MAP_PRIVATE|MAP_ANONYMOUS
    movq    $-1, %r8
    xorq    %r9, %r9
    syscall
    popq    %r9                 # roSz
    popq    %r8                 # codeSz
    cmpq    $-4095, %rax
    jae     .L_hap_fail
    movq    %rax, %r10          # patchBase

    # Copy code bytes
    movq    %r10, %rdi
    leaq    24(%r12), %rsi
    movq    %r8, %rcx
    rep movsb

    # Copy rodata bytes
    leaq    (%r10,%rbx), %rdi
    leaq    24(%r12,%r8), %rsi
    movq    %r9, %rcx
    rep movsb

    # Apply RIP-relative relocations
    leaq    24(%r12,%r8), %rsi
    addq    %r9, %rsi           # relPtr
    xorq    %rcx, %rcx
.L_hap_rel_loop:
    cmpq    %r14, %rcx
    jae     .L_hap_exps
    movl    0(%rsi), %eax       # patchOff
    movl    4(%rsi), %edx       # kind
    movq    8(%rsi), %rdi       # target
    cmpl    $2, %edx
    jne     .L_hap_rel_not2
    addq    %r10, %rdi
    addq    %rbx, %rdi
    jmp     .L_hap_rel_write
.L_hap_rel_not2:
    cmpl    $1, %edx
    je      .L_hap_rel_write
    addq    %r10, %rdi
.L_hap_rel_write:
    leaq    (%r10,%rax), %rdx   # loc = patchBase + patchOff
    subq    %rdx, %rdi          # disp = target - loc
    movl    %edi, 0(%rdx)
    addq    $16, %rsi
    incq    %rcx
    jmp     .L_hap_rel_loop

.L_hap_exps:
    xorq    %rcx, %rcx
.L_hap_exp_loop:
    cmpq    %r15, %rcx
    jae     .L_hap_done
    movq    0(%rsi), %rdi       # slotAddr
    movl    8(%rsi), %eax       # fnOff
    addq    %r10, %rax
    movq    %rax, 0(%rdi)
    addq    $16, %rsi
    incq    %rcx
    jmp     .L_hap_exp_loop

.L_hap_done:
    movq    %r15, %rax
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    ret
.L_hap_fail:
    movq    $-1, %rax
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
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

.section .note.GNU-stack,"",@progbits
