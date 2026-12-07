# runtime/windows_amd64/sys.s — zero-CRT, zero-GC Windows x86_64 runtime core.
# Directly imports kernel32.dll via PE32+ IAT (`call *__imp_<Func>(%rip)`).
#
# Internal FinCore runtime helper ABI (_fc_rt_*):
#   Args: %rdi, %rsi, %rdx, %rcx, %r8, %r9
#   Returns: %rax (and %rdx, %rcx)
#   Callee-saved: %rbx, %rbp, %r12-%r15
# All Win32 API calls use Win64 ABI (%rcx, %rdx, %r8, %r9 + 32B shadow space + 16B aligned %rsp).

.text

.equ STD_INPUT_HANDLE,   -10
.equ STD_OUTPUT_HANDLE,  -11
.equ STD_ERROR_HANDLE,   -12

.equ GENERIC_READ,       0x80000000
.equ GENERIC_WRITE,      0x40000000
.equ FILE_SHARE_READ,    1
.equ FILE_SHARE_WRITE,   2
.equ FILE_SHARE_DELETE,  4
.equ CREATE_ALWAYS,      2
.equ OPEN_EXISTING,      3
.equ FILE_ATTRIBUTE_NORMAL,    0x80
.equ FILE_ATTRIBUTE_DIRECTORY, 0x10
.equ INVALID_HANDLE,     -1
.equ WAIT_OBJECT_0,      0
.equ INFINITE,           0xFFFFFFFF
.equ MOVEFILE_REPLACE_EXISTING, 1

.equ ERR_NIL,            0
.equ ERR_EOF,            1
.equ ERR_TIMEOUT,        2
.equ ERR_CANCELLED,      3
.equ ERR_ZEROWRITE,      4
.equ ERR_CLOSED,         5
.equ ERR_IO,             6
.equ ERR_NOENT,          7
.equ ERR_NOTFOUND,       7
.equ ERR_ACCES,          8
.equ ERR_EXIST,          9
.equ ERR_EXEC,           10
.equ ERR_OVERFLOW,       11

.equ ERR_ARENAFULL,      9
.equ MAX_WIN_ARGS,       256

# ---------------------------------------------------------------------------
# Entry point: _start (Windows x64 Console PE32+ entry)
# Windows calls entry with 16-byte-misaligned RSP (return address on stack).
# Align RSP, initialize handles, QPC frequency, command-line args, call _fc_main,
# print returned error if non-nil, and ExitProcess(code).
.global _start
_start:
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $48, %rsp               # 32B shadow + 16B local (aligned to 16)

    # QueryPerformanceFrequency(&_fc_win_qpc_freq)
    leaq    _fc_win_qpc_freq(%rip), %rcx
    call    *__imp_QueryPerformanceFrequency(%rip)
    cmpq    $0, _fc_win_qpc_freq(%rip)
    jne     .L_st_handles
    movq    $10000000, _fc_win_qpc_freq(%rip)

.L_st_handles:
    movq    $STD_INPUT_HANDLE, %rcx
    call    *__imp_GetStdHandle(%rip)
    movq    %rax, _fc_win_stdin(%rip)

    movq    $STD_OUTPUT_HANDLE, %rcx
    call    *__imp_GetStdHandle(%rip)
    movq    %rax, _fc_win_stdout(%rip)

    movq    $STD_ERROR_HANDLE, %rcx
    call    *__imp_GetStdHandle(%rip)
    movq    %rax, _fc_win_stderr(%rip)

    # Parse GetCommandLineA() into _fc_win_argv_ptr / _fc_win_argv_len / _fc_rt_argc
    call    *__imp_GetCommandLineA(%rip)
    movq    %rax, %rdi
    call    .L_parse_cmdline

    # Call FinCore main (reserve 16 bytes for optional error return slot at 0(%rsp))
    subq    $16, %rsp
    movq    $0, 0(%rsp)
    xorq    %r12, %r12
    call    _fc_main
    movq    0(%rsp), %rbx           # error sentinel (0 = nil)
    addq    $16, %rsp

    testq   %rbx, %rbx
    jz      .L_st_ok
    cmpq    $0, _fc_rt_stderr_written(%rip)
    jne     .L_st_exit1
    movq    %rbx, %rdi
    call    _fc_rt_print_err
.L_st_exit1:
    movq    $1, %rcx
    call    *__imp_ExitProcess(%rip)
.L_st_ok:
    xorq    %rcx, %rcx
    call    *__imp_ExitProcess(%rip)
    ud2

# Parse Win32 command line (%rdi = cstr) into _fc_win_argv_ptr[], _fc_win_argv_len[], _fc_rt_argc
.L_parse_cmdline:
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    movq    %rdi, %rsi              # p
    xorq    %r12, %r12              # argc
    leaq    _fc_win_argv_ptr(%rip), %r13
    leaq    _fc_win_argv_len(%rip), %r14
    testq   %rsi, %rsi
    jz      .L_pc_done
.L_pc_loop:
    movzbq  (%rsi), %rax
    testq   %rax, %rax
    jz      .L_pc_done
    cmpb    $' ', %al
    je      .L_pc_skip
    cmpb    $'\t', %al
    je      .L_pc_skip
    cmpq    $MAX_WIN_ARGS, %r12
    jae     .L_pc_done
    cmpb    $'"', %al
    je      .L_pc_quoted
    movq    %rsi, %rbx              # start
.L_pc_unq:
    movzbq  (%rsi), %rax
    testq   %rax, %rax
    jz      .L_pc_store
    cmpb    $' ', %al
    je      .L_pc_store
    cmpb    $'\t', %al
    je      .L_pc_store
    incq    %rsi
    jmp     .L_pc_unq
.L_pc_quoted:
    incq    %rsi
    movq    %rsi, %rbx
.L_pc_ql:
    movzbq  (%rsi), %rax
    testq   %rax, %rax
    jz      .L_pc_store
    cmpb    $'"', %al
    je      .L_pc_qend
    incq    %rsi
    jmp     .L_pc_ql
.L_pc_qend:
    movq    %rsi, %rcx
    subq    %rbx, %rcx
    movq    %rbx, (%r13, %r12, 8)
    movq    %rcx, (%r14, %r12, 8)
    incq    %r12
    incq    %rsi
    jmp     .L_pc_loop
.L_pc_store:
    movq    %rsi, %rcx
    subq    %rbx, %rcx
    movq    %rbx, (%r13, %r12, 8)
    movq    %rcx, (%r14, %r12, 8)
    incq    %r12
    jmp     .L_pc_loop
.L_pc_skip:
    incq    %rsi
    jmp     .L_pc_loop
.L_pc_done:
    movq    %r12, _fc_rt_argc(%rip)
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    ret

.global _fc_rt_syscall6
_fc_rt_syscall6:
    movq    $-38, %rax
    ret

# ---------------------------------------------------------------------------
# Memory & String Helpers (OS-independent CPU code)

.global _fc_rt_memcpy
_fc_rt_memcpy:
    movq    %rdi, %rax
    movq    %rdx, %rcx
    cld
    rep movsb
    ret

.global _fc_rt_memmove
_fc_rt_memmove:
    movq    %rdi, %rax
    testq   %rdx, %rdx
    jz      .L_mm_done
    cmpq    %rsi, %rdi
    jbe     .L_mm_fwd
    movq    %rsi, %r8
    addq    %rdx, %r8
    cmpq    %r8, %rdi
    jae     .L_mm_fwd
    leaq    -1(%rsi, %rdx, 1), %rsi
    leaq    -1(%rdi, %rdx, 1), %rdi
    movq    %rdx, %rcx
    std
    rep movsb
    cld
    ret
.L_mm_fwd:
    movq    %rdx, %rcx
    cld
    rep movsb
.L_mm_done:
    ret

.global _fc_rt_strlen
_fc_rt_strlen:
    xorq    %rax, %rax
    testq   %rdi, %rdi
    jz      .L_sl_done
.L_sl_loop:
    cmpb    $0, (%rdi, %rax, 1)
    je      .L_sl_done
    incq    %rax
    jmp     .L_sl_loop
.L_sl_done:
    ret

.global _fc_rt_str_cmp
_fc_rt_str_cmp:
    movq    %rsi, %r8
    cmpq    %rcx, %r8
    jbe     .L_sc_min_ok
    movq    %rcx, %r8
.L_sc_min_ok:
    xorq    %r9, %r9
.L_sc_loop:
    cmpq    %r8, %r9
    jae     .L_sc_len
    movzbq  (%rdi, %r9, 1), %rax
    movzbq  (%rdx, %r9, 1), %r10
    cmpq    %r10, %rax
    jne     .L_sc_diff
    incq    %r9
    jmp     .L_sc_loop
.L_sc_diff:
    subq    %r10, %rax
    ret
.L_sc_len:
    movq    %rsi, %rax
    subq    %rcx, %rax
    ret

.global _fc_rt_bytes_eq
_fc_rt_bytes_eq:
    cmpq    %rcx, %rsi
    jne     .L_be_no
    xorq    %r8, %r8
.L_be_loop:
    cmpq    %rsi, %r8
    jae     .L_be_yes
    movb    (%rdi, %r8, 1), %al
    cmpb    (%rdx, %r8, 1), %al
    jne     .L_be_no
    incq    %r8
    jmp     .L_be_loop
.L_be_yes:
    movq    $1, %rax
    ret
.L_be_no:
    xorq    %rax, %rax
    ret

.global _fc_rt_parse_uint
_fc_rt_parse_uint:
    testq   %rsi, %rsi
    jz      .L_pu_bad
    xorq    %rax, %rax
    xorq    %rcx, %rcx
    movq    $10, %r8
.L_pu_loop:
    cmpq    %rsi, %rcx
    jae     .L_pu_ok
    movzbq  (%rdi, %rcx, 1), %r9
    subq    $'0', %r9
    cmpq    $9, %r9
    ja      .L_pu_bad
    mulq    %r8
    jc      .L_pu_bad
    addq    %r9, %rax
    jc      .L_pu_bad
    incq    %rcx
    jmp     .L_pu_loop
.L_pu_ok:
    movq    $1, %rdx
    ret
.L_pu_bad:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    ret

.global _fc_rt_format_uint
_fc_rt_format_uint:
    pushq   %rbx
    subq    $32, %rsp
    movq    %rdi, %rax
    leaq    31(%rsp), %r8
    xorq    %r9, %r9
    movq    $10, %r10
    testq   %rax, %rax
    jnz     .L_fu_div
    movb    $'0', (%r8)
    decq    %r8
    incq    %r9
    jmp     .L_fu_copy
.L_fu_div:
    xorq    %rdx, %rdx
    divq    %r10
    addb    $'0', %dl
    movb    %dl, (%r8)
    decq    %r8
    incq    %r9
    testq   %rax, %rax
    jnz     .L_fu_div
.L_fu_copy:
    incq    %r8
    cmpq    %rcx, %r9
    jbe     .L_fu_fit
    movq    %rcx, %r9
.L_fu_fit:
    movq    %rsi, %rdi
    movq    %r8, %rsi
    movq    %r9, %rcx
    cld
    rep movsb
    movq    %r9, %rax
    addq    $32, %rsp
    popq    %rbx
    ret

# ---------------------------------------------------------------------------
# Stdio & Panic (kernel32.dll WriteFile / ReadFile / ExitProcess)

# _fc_rt_write_handle(%rdi = HANDLE, %rsi = buf, %rdx = len) -> %rax = err
.L_win_write_all:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    subq    $56, %rsp               # 32B shadow + 16B local + alignment (3 pushes + rbp = 32B -> +56 = 88? wait: push rbp = aligned! 3 pushes = 24B -> +56 = 80B aligned!)
    movq    %rdi, %rbx              # handle
    movq    %rsi, %r12              # ptr
    movq    %rdx, %r13              # rem
.L_wwa_loop:
    testq   %r13, %r13
    jz      .L_wwa_ok
    movl    $0, 40(%rsp)            # bytesWritten = 0
    movq    %rbx, %rcx              # hFile
    movq    %r12, %rdx              # lpBuffer
    movq    %r13, %r8               # nNumberOfBytesToWrite
    leaq    40(%rsp), %r9           # lpNumberOfBytesWritten
    movq    $0, 32(%rsp)            # lpOverlapped = NULL
    call    *__imp_WriteFile(%rip)
    testl   %eax, %eax
    jz      .L_wwa_err
    movl    40(%rsp), %eax
    testl   %eax, %eax
    jz      .L_wwa_zero
    movl    %eax, %eax
    addq    %rax, %r12
    subq    %rax, %r13
    jmp     .L_wwa_loop
.L_wwa_ok:
    xorq    %rax, %rax
    jmp     .L_wwa_ret
.L_wwa_zero:
    movq    $ERR_ZEROWRITE, %rax
    jmp     .L_wwa_ret
.L_wwa_err:
    movq    $ERR_IO, %rax
.L_wwa_ret:
    addq    $56, %rsp
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_write_all(%rdi = fd_or_1_2, %rsi = ptr, %rdx = len) -> %rax = err
.global _fc_rt_write_all
_fc_rt_write_all:
    cmpq    $1, %rdi
    je      .L_wa_out
    cmpq    $2, %rdi
    je      .L_wa_err
    jmp     .L_win_write_all
.L_wa_out:
    movq    _fc_win_stdout(%rip), %rdi
    jmp     .L_win_write_all
.L_wa_err:
    movq    _fc_win_stderr(%rip), %rdi
    jmp     .L_win_write_all

.global _fc_rt_write_stdout
_fc_rt_write_stdout:
    movq    %rsi, %rdx
    movq    %rdi, %rsi
    movq    _fc_win_stdout(%rip), %rdi
    jmp     .L_win_write_all

.global _fc_rt_write_stderr
_fc_rt_write_stderr:
    movq    $1, _fc_rt_stderr_written(%rip)
    movq    %rsi, %rdx
    movq    %rdi, %rsi
    movq    _fc_win_stderr(%rip), %rdi
    jmp     .L_win_write_all

# _fc_rt_read_stdin(%rdi = buf_ptr, %rsi = buf_len) -> (%rax = n, %rdx = err)
.global _fc_rt_read_stdin
_fc_rt_read_stdin:
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $64, %rsp               # aligned to 16
    movl    $0, 48(%rsp)
    movq    _fc_win_stdin(%rip), %rcx
    movq    %rdi, %rdx
    movq    %rsi, %r8
    leaq    48(%rsp), %r9
    movq    $0, 32(%rsp)
    call    *__imp_ReadFile(%rip)
    testl   %eax, %eax
    jz      .L_rs_err
    movl    48(%rsp), %eax
    testl   %eax, %eax
    jz      .L_rs_eof
    movl    %eax, %eax
    xorq    %rdx, %rdx
    jmp     .L_rs_ret
.L_rs_eof:
    xorq    %rax, %rax
    movq    $ERR_EOF, %rdx
    jmp     .L_rs_ret
.L_rs_err:
    xorq    %rax, %rax
    movq    $ERR_IO, %rdx
.L_rs_ret:
    addq    $64, %rsp
    popq    %rbp
    ret

# _fc_rt_read_stdin_timeout(%rdi = buf, %rsi = len, %rdx = timeout_ms) -> (%rax = n, %rdx = err)
.global _fc_rt_read_stdin_timeout
_fc_rt_read_stdin_timeout:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    subq    $48, %rsp               # 2 pushes (16B) + 48B = 64B aligned
    movq    %rdi, %rbx
    movq    %rsi, %r12
    movq    _fc_win_stdin(%rip), %rcx
    movq    %rdx, %rdx
    call    *__imp_WaitForSingleObject(%rip)
    cmpl    $WAIT_OBJECT_0, %eax
    jne     .L_rst_to
    movq    %rbx, %rdi
    movq    %r12, %rsi
    call    _fc_rt_read_stdin
    jmp     .L_rst_ret
.L_rst_to:
    xorq    %rax, %rax
    movq    $ERR_TIMEOUT, %rdx
.L_rst_ret:
    addq    $48, %rsp
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

.global _fc_rt_term_raw
_fc_rt_term_raw:
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $48, %rsp
    # Enable UTF-8 console input/output code pages (CP_UTF8 = 65001)
    movl    $65001, %ecx
    call    *__imp_SetConsoleOutputCP(%rip)
    movl    $65001, %ecx
    call    *__imp_SetConsoleCP(%rip)
    # Configure stdin for raw ANSI/VT100 input (Windows Terminal / ConPTY / ConHost)
    movq    _fc_win_stdin(%rip), %rcx
    leaq    _fc_term_orig(%rip), %rdx
    call    *__imp_GetConsoleMode(%rip)
    testl   %eax, %eax
    jz      .L_tr_out
    movl    _fc_term_orig(%rip), %edx
    andl    $0xFFFFFFB8, %edx       # clear PROCESSED_INPUT(1)|LINE_INPUT(2)|ECHO_INPUT(4)|QUICK_EDIT(0x40)
    orl     $0x0280, %edx           # set ENABLE_VIRTUAL_TERMINAL_INPUT(0x200)|ENABLE_EXTENDED_FLAGS(0x80)
    movq    _fc_win_stdin(%rip), %rcx
    call    *__imp_SetConsoleMode(%rip)
.L_tr_out:
    # Enable ANSI/TrueColor VT100 escape sequences on stdout
    movq    _fc_win_stdout(%rip), %rcx
    leaq    _fc_term_out_orig(%rip), %rdx
    call    *__imp_GetConsoleMode(%rip)
    testl   %eax, %eax
    jz      .L_tr_ok
    movl    _fc_term_out_orig(%rip), %edx
    orl     $0x000C, %edx           # ENABLE_VIRTUAL_TERMINAL_PROCESSING(4)|DISABLE_NEWLINE_AUTO_RETURN(8)
    movq    _fc_win_stdout(%rip), %rcx
    call    *__imp_SetConsoleMode(%rip)
.L_tr_ok:
    xorq    %rax, %rax
    addq    $48, %rsp
    popq    %rbp
    ret

.global _fc_rt_term_restore
_fc_rt_term_restore:
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $48, %rsp
    movq    _fc_win_stdin(%rip), %rcx
    movl    _fc_term_orig(%rip), %edx
    call    *__imp_SetConsoleMode(%rip)
    movq    _fc_win_stdout(%rip), %rcx
    movl    _fc_term_out_orig(%rip), %edx
    call    *__imp_SetConsoleMode(%rip)
    addq    $48, %rsp
    popq    %rbp
    ret

.global _fc_rt_term_size
_fc_rt_term_size:
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $64, %rsp
    movq    _fc_win_stdout(%rip), %rcx
    leaq    32(%rsp), %rdx          # CONSOLE_SCREEN_BUFFER_INFO (22 bytes)
    call    *__imp_GetConsoleScreenBufferInfo(%rip)
    testl   %eax, %eax
    jz      .L_ts_def
    # srWindow at +10: Left(i16), Top(i16), Right(i16), Bottom(i16)
    movzwl  46(%rsp), %eax          # Right
    movzwl  42(%rsp), %ecx          # Left
    subl    %ecx, %eax
    incl    %eax                    # cols
    movzwl  48(%rsp), %edx          # Bottom
    movzwl  44(%rsp), %ecx          # Top
    subl    %ecx, %edx
    incl    %edx                    # rows
    jmp     .L_ts_ret
.L_ts_def:
    movq    $80, %rax
    movq    $24, %rdx
.L_ts_ret:
    addq    $64, %rsp
    popq    %rbp
    ret

# _fc_rt_write_u64_dec(%rdi = val) — writes unsigned decimal to stderr
_fc_rt_write_u64_dec:
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $32, %rsp
    leaq    32(%rsp), %r9
    movq    %r9, %r8
    movq    %rdi, %rax
    movq    $10, %rcx
.L_pdec_loop:
    xorq    %rdx, %rdx
    divq    %rcx
    addq    $48, %rdx
    decq    %r9
    movb    %dl, (%r9)
    testq   %rax, %rax
    jnz     .L_pdec_loop
    movq    %r9, %rdi
    movq    %r8, %rsi
    subq    %r9, %rsi
    call    _fc_rt_write_stderr
    addq    $32, %rsp
    popq    %rbp
    ret

# _fc_rt_write_u64_hex(%rdi = val) — writes 16-digit lowercase hex to stderr
_fc_rt_write_u64_hex:
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $32, %rsp
    leaq    32(%rsp), %r9
    leaq    .L_hex_digits(%rip), %r8
    movq    %rdi, %rax
    movq    $16, %r10
.L_phex_loop:
    movq    %rax, %rcx
    andq    $15, %rcx
    movb    (%r8, %rcx), %dl
    decq    %r9
    movb    %dl, (%r9)
    shrq    $4, %rax
    decq    %r10
    jnz     .L_phex_loop
    movq    %r9, %rdi
    movq    $16, %rsi
    call    _fc_rt_write_stderr
    addq    $32, %rsp
    popq    %rbp
    ret

# _fc_rt_print_backtrace(%rdi = start_rbp) — walks %rbp chain safely (max 16 frames)
_fc_rt_print_backtrace:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    movq    %rdi, %rbx
    xorq    %r12, %r12
    leaq    .L_panic_bt(%rip), %rdi
    movq    $11, %rsi
    call    _fc_rt_write_stderr
.L_bt_loop:
    testq   %rbx, %rbx
    jz      .L_bt_done
    testq   $7, %rbx
    jnz     .L_bt_done
    cmpq    %rsp, %rbx
    jb      .L_bt_done
    movq    %rsp, %rax
    addq    $8388608, %rax
    cmpq    %rax, %rbx
    jae     .L_bt_done
    movq    8(%rbx), %r13
    movq    0(%rbx), %r14
    testq   %r13, %r13
    jz      .L_bt_done
    leaq    .L_panic_frame(%rip), %rdi
    movq    $3, %rsi
    call    _fc_rt_write_stderr
    movq    %r12, %rdi
    call    _fc_rt_write_u64_dec
    leaq    .L_panic_hex(%rip), %rdi
    movq    $3, %rsi
    call    _fc_rt_write_stderr
    movq    %r13, %rdi
    call    _fc_rt_write_u64_hex
    leaq    .L_nl(%rip), %rdi
    movq    $1, %rsi
    call    _fc_rt_write_stderr
    cmpq    %rbx, %r14
    jbe     .L_bt_done
    movq    %r14, %rbx
    incq    %r12
    cmpq    $16, %r12
    jb      .L_bt_loop
.L_bt_done:
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

.global _fc_rt_panic_bounds_loc
# _fc_rt_panic_bounds_loc(%rdi=file_ptr, %rsi=file_len, %rdx=line, %rcx=idx, %r8=len)
_fc_rt_panic_bounds_loc:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $40, %rsp
    movq    %rdi, %rbx
    movq    %rsi, %r12
    movq    %rdx, %r13
    movq    %rcx, %r14
    movq    %r8, %r15
    leaq    .L_panic_at(%rip), %rdi
    movq    $9, %rsi
    call    _fc_rt_write_stderr
    testq   %r12, %r12
    jz      .L_pbl_no_file
    movq    %rbx, %rdi
    movq    %r12, %rsi
    call    _fc_rt_write_stderr
.L_pbl_no_file:
    leaq    .L_panic_colon(%rip), %rdi
    movq    $1, %rsi
    call    _fc_rt_write_stderr
    movq    %r13, %rdi
    call    _fc_rt_write_u64_dec
    leaq    .L_panic_idx(%rip), %rdi
    movq    $8, %rsi
    call    _fc_rt_write_stderr
    movq    %r14, %rdi
    call    _fc_rt_write_u64_dec
    leaq    .L_panic_oor(%rip), %rdi
    movq    $18, %rsi
    call    _fc_rt_write_stderr
    movq    %r15, %rdi
    call    _fc_rt_write_u64_dec
    leaq    .L_panic_rbr(%rip), %rdi
    movq    $2, %rsi
    call    _fc_rt_write_stderr
    movq    %rbp, %rdi
    call    _fc_rt_print_backtrace
    movq    $2, %rcx
    call    *__imp_ExitProcess(%rip)
    ud2

.global _fc_rt_panic
_fc_rt_panic:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    subq    $48, %rsp
    movq    %rdi, %rbx
    movq    %rsi, %r12
    leaq    .L_panic_prefix(%rip), %rdi
    movq    $7, %rsi
    call    _fc_rt_write_stderr
    movq    %rbx, %rdi
    movq    %r12, %rsi
    call    _fc_rt_write_stderr
    leaq    .L_nl(%rip), %rdi
    movq    $1, %rsi
    call    _fc_rt_write_stderr
    movq    %rbp, %rdi
    call    _fc_rt_print_backtrace
    movq    $2, %rcx
    call    *__imp_ExitProcess(%rip)
    ud2

.global _fc_rt_panic_bounds
_fc_rt_panic_bounds:
    leaq    .L_panic_bounds(%rip), %rdi
    movq    $19, %rsi
    call    _fc_rt_panic

.global _fc_rt_panic_div0
_fc_rt_panic_div0:
    leaq    .L_panic_div0(%rip), %rdi
    movq    $16, %rsi
    call    _fc_rt_panic

.global _fc_rt_print_err
_fc_rt_print_err:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    subq    $40, %rsp
    movq    %rdi, %rbx
    leaq    .L_err_prefix(%rip), %rdi
    movq    $7, %rsi
    call    _fc_rt_write_stderr
    leaq    .L_err_msg_io(%rip), %rdi
    movq    $10, %rsi
    cmpq    $ERR_NOTFOUND, %rbx
    jne     .L_pe_go
    leaq    .L_err_msg_nf(%rip), %rdi
    movq    $9, %rsi
.L_pe_go:
    call    _fc_rt_write_stderr
    leaq    .L_nl(%rip), %rdi
    movq    $1, %rsi
    call    _fc_rt_write_stderr
    addq    $40, %rsp
    popq    %rbx
    popq    %rbp
    ret

# ---------------------------------------------------------------------------
# Env & Args (kernel32.dll GetEnvironmentVariableA)

.global _fc_rt_args_count
_fc_rt_args_count:
    movq    _fc_rt_argc(%rip), %rax
    ret

.global _fc_rt_arg
_fc_rt_arg:
    cmpq    _fc_rt_argc(%rip), %rdi
    jae     .L_arg_oob
    leaq    _fc_win_argv_ptr(%rip), %rax
    movq    (%rax, %rdi, 8), %rax
    leaq    _fc_win_argv_len(%rip), %rcx
    movq    (%rcx, %rdi, 8), %rdx
    ret
.L_arg_oob:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    ret

# _fc_rt_getenv(%rdi = name_ptr, %rsi = name_len) -> (%rax = ptr, %rdx = len, %rcx = ok)
# Zero-allocation lookup directly over OS GetEnvironmentStringsA block.
.global _fc_rt_getenv
_fc_rt_getenv:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    subq    $40, %rsp               # 32B Win64 shadow + 8B align
    movq    %rdi, %r12              # name_ptr
    movq    %rsi, %r13              # name_len
    testq   %r13, %r13
    jz      .L_ge_no
    movq    _fc_win_env_block(%rip), %rbx
    testq   %rbx, %rbx
    jnz     .L_ge_scan
    call    *__imp_GetEnvironmentStringsA(%rip)
    testq   %rax, %rax
    jz      .L_ge_no
    movq    %rax, _fc_win_env_block(%rip)
    movq    %rax, %rbx
.L_ge_scan:
    movzbl  (%rbx), %eax
    testl   %eax, %eax
    jz      .L_ge_no
    xorq    %rcx, %rcx
.L_ge_cmp:
    cmpq    %r13, %rcx
    je      .L_ge_check_eq
    movzbl  (%rbx, %rcx, 1), %eax
    testl   %eax, %eax
    jz      .L_ge_next
    movzbl  (%r12, %rcx, 1), %edx
    leal    -65(%eax), %r8d
    cmpl    $26, %r8d
    jae     .L_ge_n1
    orl     $32, %eax
.L_ge_n1:
    leal    -65(%edx), %r8d
    cmpl    $26, %r8d
    jae     .L_ge_n2
    orl     $32, %edx
.L_ge_n2:
    cmpl    %edx, %eax
    jne     .L_ge_next
    incq    %rcx
    jmp     .L_ge_cmp
.L_ge_check_eq:
    cmpb    $'=', (%rbx, %rcx, 1)
    jne     .L_ge_next
    leaq    1(%rbx, %rcx, 1), %rdi  # val_ptr
    pushq   %rdi
    call    _fc_rt_strlen
    popq    %rdi
    movq    %rax, %rdx              # val_len
    movq    %rdi, %rax              # val_ptr
    movq    $1, %rcx                # ok = true
    jmp     .L_ge_ret
.L_ge_next:
    movq    %rbx, %rdi
    call    _fc_rt_strlen
    leaq    1(%rbx, %rax, 1), %rbx
    jmp     .L_ge_scan
.L_ge_no:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    xorq    %rcx, %rcx
.L_ge_ret:
    addq    $40, %rsp
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret
# ---------------------------------------------------------------------------
# Clock & Deterministic Simulation (QPC + FileTime + Sleep)

.global _fc_rt_sim_enter
_fc_rt_sim_enter:
    movq    %rdi, _fc_sim_mono_ns(%rip)
    movq    %rsi, _fc_sim_unix_ns(%rip)
    movq    $1, _fc_sim_active(%rip)
    ret

.global _fc_rt_sim_exit
_fc_rt_sim_exit:
    movq    $0, _fc_sim_active(%rip)
    movq    $0, _fc_sim_chaos_permille(%rip)
    movq    $0, _fc_sim_latency_ns(%rip)
    ret

.global _fc_rt_sim_advance
_fc_rt_sim_advance:
    addq    %rdi, _fc_sim_mono_ns(%rip)
    addq    %rdi, _fc_sim_unix_ns(%rip)
    ret

.global _fc_rt_sim_now
_fc_rt_sim_now:
    movq    _fc_sim_mono_ns(%rip), %rax
    ret

# _fc_rt_sim_set_chaos(%rdi = seed, %rsi = permille, %rdx = max_latency_ns)
.global _fc_rt_sim_set_chaos
_fc_rt_sim_set_chaos:
    movq    %rdi, _fc_sim_seed(%rip)
    movabsq $0x9e3779b97f4a7c15, %rax
    xorq    %rdi, %rax
    movq    %rax, _fc_sim_rng_state(%rip)
    movq    %rsi, _fc_sim_chaos_permille(%rip)
    movq    %rdx, _fc_sim_latency_ns(%rip)
    movq    $0, _fc_sim_net_ops(%rip)
    movq    $0, _fc_sim_fault_count(%rip)
    ret

# _fc_rt_sim_next_u64() -> %rax (SplitMix64 deterministic PRNG)
.global _fc_rt_sim_next_u64
_fc_rt_sim_next_u64:
    movabsq $0x9e3779b97f4a7c15, %rcx
    addq    %rcx, _fc_sim_rng_state(%rip)
    movq    _fc_sim_rng_state(%rip), %rax
    movq    %rax, %rdx
    shrq    $30, %rdx
    xorq    %rdx, %rax
    movabsq $0xbf58476d1ce4e5b9, %rcx
    imulq   %rcx, %rax
    movq    %rax, %rdx
    shrq    $27, %rdx
    xorq    %rdx, %rax
    movabsq $0x94d049bb133111eb, %rcx
    imulq   %rcx, %rax
    movq    %rax, %rdx
    shrq    $31, %rdx
    xorq    %rdx, %rax
    ret

# _fc_rt_sim_fault_check() -> %rax (1 if chaos fault injected, 0 otherwise)
.global _fc_rt_sim_fault_check
_fc_rt_sim_fault_check:
    cmpq    $0, _fc_sim_active(%rip)
    je      .L_sfc_none
    incq    _fc_sim_net_ops(%rip)
    movq    _fc_sim_latency_ns(%rip), %rcx
    testq   %rcx, %rcx
    jz      .L_sfc_check_drop
    call    _fc_rt_sim_next_u64
    xorq    %rdx, %rdx
    movq    _fc_sim_latency_ns(%rip), %rcx
    divq    %rcx
    addq    %rdx, _fc_sim_mono_ns(%rip)
    addq    %rdx, _fc_sim_unix_ns(%rip)
.L_sfc_check_drop:
    movq    _fc_sim_chaos_permille(%rip), %rcx
    testq   %rcx, %rcx
    jz      .L_sfc_none
    call    _fc_rt_sim_next_u64
    xorq    %rdx, %rdx
    movq    $1000, %rcx
    divq    %rcx
    cmpq    _fc_sim_chaos_permille(%rip), %rdx
    jae     .L_sfc_none
    incq    _fc_sim_fault_count(%rip)
    movq    $1, %rax
    ret
.L_sfc_none:
    xorq    %rax, %rax
    ret

.global _fc_rt_sim_get_seed
_fc_rt_sim_get_seed:
    movq    _fc_sim_seed(%rip), %rax
    ret

.global _fc_rt_sim_get_chaos
_fc_rt_sim_get_chaos:
    movq    _fc_sim_chaos_permille(%rip), %rax
    ret

.global _fc_rt_sim_get_ops
_fc_rt_sim_get_ops:
    movq    _fc_sim_net_ops(%rip), %rax
    ret

.global _fc_rt_sim_get_faults
_fc_rt_sim_get_faults:
    movq    _fc_sim_fault_count(%rip), %rax
    ret

.global _fc_rt_hot_apply
_fc_rt_hot_apply:
    movq    $-1, %rax
    ret

# _fc_rt_clock_now() -> %rax = monotonic ns
.global _fc_rt_clock_now
_fc_rt_clock_now:
    cmpq    $0, _fc_sim_active(%rip)
    jne     .L_cn_sim
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $48, %rsp
    leaq    32(%rsp), %rcx
    call    *__imp_QueryPerformanceCounter(%rip)
    movq    32(%rsp), %rax          # ticks
    movq    _fc_win_qpc_freq(%rip), %rcx
    # ns = (ticks / freq) * 1e9 + ((ticks % freq) * 1e9) / freq
    xorq    %rdx, %rdx
    divq    %rcx                    # rax = secs, rdx = rem
    movq    $1000000000, %r8
    imulq   %r8, %rax               # rax = secs * 1e9
    movq    %rax, %r9
    movq    %rdx, %rax
    mulq    %r8                     # rdx:rax = rem * 1e9
    divq    %rcx
    addq    %r9, %rax
    addq    $48, %rsp
    popq    %rbp
    ret
.L_cn_sim:
    movq    _fc_sim_mono_ns(%rip), %rax
    ret

# _fc_rt_clock_unix_ns() -> %rax = unix epoch ns
.global _fc_rt_clock_unix_ns
_fc_rt_clock_unix_ns:
    cmpq    $0, _fc_sim_active(%rip)
    jne     .L_cu_sim
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $48, %rsp
    leaq    32(%rsp), %rcx
    call    *__imp_GetSystemTimeAsFileTime(%rip)
    movq    32(%rsp), %rax          # 100ns ticks since 1601-01-01
    movabsq $116444736000000000, %rcx
    subq    %rcx, %rax
    imulq   $100, %rax, %rax
    addq    $48, %rsp
    popq    %rbp
    ret
.L_cu_sim:
    movq    _fc_sim_unix_ns(%rip), %rax
    ret

# _fc_rt_clock_sleep(%rdi = state, %rsi = deadline, %rdx = dur_ns) -> %rax = err
.global _fc_rt_clock_sleep
_fc_rt_clock_sleep:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    subq    $40, %rsp
    movq    %rdi, %rbx              # state
    movq    %rsi, %r12              # deadline
    movq    %rdx, %r13              # dur_ns

    # Check cancellation/deadline first
    call    _fc_rt_ctx_err
    testq   %rax, %rax
    jnz     .L_cs_ret

    cmpq    $0, _fc_sim_active(%rip)
    jne     .L_cs_sim

    # Clamp by deadline if set
    testq   %r12, %r12
    jz      .L_cs_do_sleep
    call    _fc_rt_clock_now
    cmpq    %r12, %rax
    jae     .L_cs_to
    movq    %r12, %rcx
    subq    %rax, %rcx
    cmpq    %rcx, %r13
    jbe     .L_cs_do_sleep
    movq    %rcx, %r13
.L_cs_do_sleep:
    # Convert ns -> ms (round up if >0)
    movq    %r13, %rax
    addq    $999999, %rax
    xorq    %rdx, %rdx
    movq    $1000000, %rcx
    divq    %rcx
    movq    %rax, %rcx
    call    *__imp_Sleep(%rip)
    movq    %rbx, %rdi
    movq    %r12, %rsi
    call    _fc_rt_ctx_err
    jmp     .L_cs_ret
.L_cs_sim:
    movq    _fc_sim_mono_ns(%rip), %rax
    addq    %r13, %rax
    testq   %r12, %r12
    jz      .L_cs_sim_ok
    cmpq    %r12, %rax
    jb      .L_cs_sim_ok
    movq    %r12, _fc_sim_mono_ns(%rip)
    jmp     .L_cs_to
.L_cs_sim_ok:
    movq    %rax, _fc_sim_mono_ns(%rip)
    addq    %r13, _fc_sim_unix_ns(%rip)
    xorq    %rax, %rax
    jmp     .L_cs_ret
.L_cs_to:
    movq    $ERR_TIMEOUT, %rax
.L_cs_ret:
    addq    $40, %rsp
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# ---------------------------------------------------------------------------
# Ambient Structured Cancellation

.global _fc_rt_ambient_ctx
_fc_rt_ambient_ctx:
    movq    _fc_ambient_state(%rip), %rax
    movq    _fc_ambient_deadline(%rip), %rdx
    ret

.global _fc_rt_ctx_err
_fc_rt_ctx_err:
    testq   %rdi, %rdi
    jz      .L_sys_ce_dl
    movl    0(%rdi), %eax
    testl   %eax, %eax
    jz      .L_sys_ce_dl
    movq    $ERR_CANCELLED, %rax
    ret
.L_sys_ce_dl:
    testq   %rsi, %rsi
    jz      .L_sys_ce_ok
    pushq   %rsi
    call    _fc_rt_clock_now
    popq    %rsi
    cmpq    %rsi, %rax
    jb      .L_sys_ce_ok
    movq    $ERR_TIMEOUT, %rax
    ret
.L_sys_ce_ok:
    xorq    %rax, %rax
    ret

.global _fc_rt_ambient_err
_fc_rt_ambient_err:
    movq    _fc_ambient_state(%rip), %rdi
    movq    _fc_ambient_deadline(%rip), %rsi
    jmp     _fc_rt_ctx_err

.global _fc_rt_ambient_set
_fc_rt_ambient_set:
    movq    %rdi, _fc_ambient_state(%rip)
    movq    %rsi, _fc_ambient_deadline(%rip)
    ret

.global _fc_rt_ambient_push_timeout
_fc_rt_ambient_push_timeout:
    pushq   %rbx
    movq    %rsi, %rbx
    movq    _fc_ambient_state(%rip), %rax
    movq    _fc_ambient_deadline(%rip), %rdx
    movq    %rax, 0(%rbx)
    movq    %rdx, 8(%rbx)
    movq    %rdi, %rsi              # dur_ns
    movq    %rdx, %rdi              # old_deadline
    call    _fc_rt_ctx_with_timeout
    movq    %rax, _fc_ambient_deadline(%rip)
    popq    %rbx
    ret

.global _fc_rt_ambient_push_shield
_fc_rt_ambient_push_shield:
    pushq   %rbx
    movq    %rsi, %rbx
    movq    _fc_ambient_state(%rip), %rax
    movq    _fc_ambient_deadline(%rip), %rdx
    movq    %rax, 0(%rbx)
    movq    %rdx, 8(%rbx)
    movq    %rdi, %rsi
    xorq    %rdi, %rdi
    call    _fc_rt_ctx_with_timeout
    movq    $0, _fc_ambient_state(%rip)
    movq    %rax, _fc_ambient_deadline(%rip)
    popq    %rbx
    ret

.global _fc_rt_ambient_pop
_fc_rt_ambient_pop:
    movq    0(%rdi), %rax
    movq    8(%rdi), %rdx
    movq    %rax, _fc_ambient_state(%rip)
    movq    %rdx, _fc_ambient_deadline(%rip)
    ret

# ---------------------------------------------------------------------------
# Filesystem (kernel32.dll CreateFileA / ReadFile / WriteFile / FindFirstFileA / etc.)

# _fc_rt_fs_read_file_into(%rdi = path_ptr, %rsi = path_len, %rdx = dst, %rcx = cap) -> (%rax = n, %rdx = err)
.global _fc_rt_fs_read_file_into
_fc_rt_fs_read_file_into:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    subq    $4176, %rsp             # 4 pushes (32B) + 4176B = 4208B aligned
    movq    %rdx, %r12              # dst
    movq    %rcx, %r13              # cap
    cmpq    $4095, %rsi
    ja      .L_rf_io
    leaq    64(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)

    # CreateFileA(path, GENERIC_READ, FILE_SHARE_READ|WRITE|DELETE, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL)
    movq    %rbx, %rcx
    movl    $GENERIC_READ, %edx
    movq    $(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), %r8
    xorq    %r9, %r9
    movq    $OPEN_EXISTING, 32(%rsp)
    movq    $FILE_ATTRIBUTE_NORMAL, 40(%rsp)
    movq    $0, 48(%rsp)
    call    *__imp_CreateFileA(%rip)
    cmpq    $INVALID_HANDLE, %rax
    je      .L_rf_nf
    movq    %rax, %r14              # hFile
    xorq    %rbx, %rbx              # total read
.L_rf_loop:
    movq    %r13, %r8
    subq    %rbx, %r8
    jz      .L_rf_close_ok
    movl    $0, 56(%rsp)
    movq    %r14, %rcx
    leaq    (%r12, %rbx, 1), %rdx
    leaq    56(%rsp), %r9
    movq    $0, 32(%rsp)
    call    *__imp_ReadFile(%rip)
    testl   %eax, %eax
    jz      .L_rf_close_io
    movl    56(%rsp), %eax
    testl   %eax, %eax
    jz      .L_rf_close_ok
    movl    %eax, %eax
    addq    %rax, %rbx
    jmp     .L_rf_loop
.L_rf_close_ok:
    movq    %r14, %rcx
    call    *__imp_CloseHandle(%rip)
    movq    %rbx, %rax
    xorq    %rdx, %rdx
    jmp     .L_rf_ret
.L_rf_close_io:
    movq    %r14, %rcx
    call    *__imp_CloseHandle(%rip)
.L_rf_io:
    xorq    %rax, %rax
    movq    $ERR_IO, %rdx
    jmp     .L_rf_ret
.L_rf_nf:
    xorq    %rax, %rax
    movq    $ERR_NOTFOUND, %rdx
.L_rf_ret:
    addq    $4176, %rsp
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_write_file(%rdi = path_ptr, %rsi = path_len, %rdx = data_ptr, %rcx = data_len) -> %rax = err
.global _fc_rt_fs_write_file
_fc_rt_fs_write_file:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    subq    $4176, %rsp
    movq    %rdx, %r12              # data_ptr
    movq    %rcx, %r13              # data_len
    cmpq    $4095, %rsi
    ja      .L_wf_io
    leaq    64(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)

    movq    %rbx, %rcx
    movl    $GENERIC_WRITE, %edx
    xorq    %r8, %r8
    xorq    %r9, %r9
    movq    $CREATE_ALWAYS, 32(%rsp)
    movq    $FILE_ATTRIBUTE_NORMAL, 40(%rsp)
    movq    $0, 48(%rsp)
    call    *__imp_CreateFileA(%rip)
    cmpq    $INVALID_HANDLE, %rax
    je      .L_wf_io
    movq    %rax, %r14
    movq    %r14, %rdi
    movq    %r12, %rsi
    movq    %r13, %rdx
    call    .L_win_write_all
    movq    %rax, %rbx
    movq    %r14, %rcx
    call    *__imp_CloseHandle(%rip)
    movq    %rbx, %rax
    jmp     .L_wf_ret
.L_wf_io:
    movq    $ERR_IO, %rax
.L_wf_ret:
    addq    $4176, %rsp
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_append_file(%rdi = path_ptr, %rsi = path_len, %rdx = data_ptr, %rcx = data_len) -> %rax = err
.global _fc_rt_fs_append_file
_fc_rt_fs_append_file:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    subq    $4096, %rsp
    testb   $0, (%rsp)
    subq    $80, %rsp
    movq    %rdx, %r12              # data_ptr
    movq    %rcx, %r13              # data_len
    cmpq    $4095, %rsi
    ja      .L_af_io
    leaq    64(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)

    movq    %rbx, %rcx
    movl    $4, %edx                # FILE_APPEND_DATA (0x00000004)
    xorq    %r8, %r8
    xorq    %r9, %r9
    movq    $4, 32(%rsp)            # OPEN_ALWAYS (4)
    movq    $FILE_ATTRIBUTE_NORMAL, 40(%rsp)
    movq    $0, 48(%rsp)
    call    *__imp_CreateFileA(%rip)
    cmpq    $INVALID_HANDLE, %rax
    je      .L_af_io
    movq    %rax, %r14
    movq    %r14, %rdi
    movq    %r12, %rsi
    movq    %r13, %rdx
    call    .L_win_write_all
    movq    %rax, %rbx
    movq    %r14, %rcx
    call    *__imp_CloseHandle(%rip)
    movq    %rbx, %rax
    jmp     .L_af_ret
.L_af_io:
    movq    $ERR_IO, %rax
.L_af_ret:
    addq    $4176, %rsp
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_chmod_exec — no-op on Windows (.exe executability is by extension)
.global _fc_rt_fs_chmod_exec
_fc_rt_fs_chmod_exec:
    ret

# _fc_rt_fs_rename(%rdi = old_ptr, %rsi = old_len, %rdx = new_ptr, %rcx = new_len) -> %rax = err
.global _fc_rt_fs_rename
_fc_rt_fs_rename:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $32, %rsp
    cmpq    $4095, %rsi
    ja      .L_wrn_io
    cmpq    $4095, %rcx
    ja      .L_wrn_io
    movq    %rdx, %r12
    movq    %rcx, %r13
    leaq    32(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)
    leaq    4128(%rsp), %r14
    movq    %r13, %rcx
    movq    %r12, %rsi
    movq    %r14, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)
    movq    %rbx, %rcx
    movq    %r14, %rdx
    movq    $MOVEFILE_REPLACE_EXISTING, %r8
    call    *__imp_MoveFileExA(%rip)
    testl   %eax, %eax
    jz      .L_wrn_io
    xorq    %rax, %rax
    jmp     .L_wrn_ret
.L_wrn_io:
    movq    $ERR_IO, %rax
.L_wrn_ret:
    addq    $8224, %rsp
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

.global _fc_rt_serial_open
_fc_rt_serial_open:
.global _fc_rt_serial_touch1200
_fc_rt_serial_touch1200:
.global _fc_rt_serial_read_ms
_fc_rt_serial_read_ms:
.global _fc_rt_serial_write
_fc_rt_serial_write:
.global _fc_rt_serial_close
_fc_rt_serial_close:
    movq    $-1, %rax
    ret

# _fc_rt_fs_is_dir(%rdi = path_ptr, %rsi = path_len) -> %rax (0/1)
.global _fc_rt_fs_is_dir
_fc_rt_fs_is_dir:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $40, %rsp
    cmpq    $4095, %rsi
    ja      .L_id_no
    leaq    32(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)
    movq    %rbx, %rcx
    call    *__imp_GetFileAttributesA(%rip)
    cmpl    $-1, %eax
    je      .L_id_no
    andl    $FILE_ATTRIBUTE_DIRECTORY, %eax
    setne   %al
    movzbq  %al, %rax
    jmp     .L_id_ret
.L_id_no:
    xorq    %rax, %rax
.L_id_ret:
    addq    $4136, %rsp
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_list_fc(%rdi = dir_ptr, %rsi = dir_len, %rdx = out_strings_ptr, %rcx = out_cap, %r8 = nbuf_ptr, %r9 = nbuf_cap)
# -> (%rax = count, %rdx = err)
.global _fc_rt_fs_list_fc
_fc_rt_fs_list_fc:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $4552, %rsp             # 5 pushes (40B) + 4552B = 4592B aligned; 32B shadow + WIN32_FIND_DATAA (320B at +32) + pattern (4096B at +384) + nbuf state at -48/-56/-64(%rbp)
    movq    %r8, -48(%rbp)          # nbuf_ptr
    movq    %r9, -56(%rbp)          # nbuf_cap
    movq    $0,  -64(%rbp)          # nbuf_used
    movq    %rdx, %r12              # out_ptr
    movq    %rcx, %r13              # out_cap
    cmpq    $4080, %rsi
    ja      .L_lf_err
    leaq    384(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $'\\', (%rdi)
    movb    $'*', 1(%rdi)
    movb    $'.', 2(%rdi)
    movb    $'f', 3(%rdi)
    movb    $'c', 4(%rdi)
    movb    $0, 5(%rdi)

    movq    %rbx, %rcx
    leaq    32(%rsp), %rdx          # WIN32_FIND_DATAA (cFileName at +44)
    call    *__imp_FindFirstFileA(%rip)
    cmpq    $INVALID_HANDLE, %rax
    je      .L_lf_empty
    movq    %rax, %r14              # hFind
    xorq    %r15, %r15              # count
.L_lf_loop:
    cmpq    %r13, %r15
    jae     .L_lf_full
    # Skip directories
    movl    32(%rsp), %eax
    andl    $FILE_ATTRIBUTE_DIRECTORY, %eax
    jnz     .L_lf_next
    leaq    76(%rsp), %rdi          # cFileName (32 + 44)
    call    _fc_rt_strlen
    movq    %rax, %rbx              # nameLen
    movq    -64(%rbp), %rcx         # nbuf_used
    movq    %rcx, %rdx
    addq    %rbx, %rdx
    cmpq    -56(%rbp), %rdx
    ja      .L_lf_full
    movq    %rdx, -64(%rbp)
    movq    -48(%rbp), %rax
    addq    %rcx, %rax              # dst = nbuf_ptr + old_used
    movq    %rax, %rdi
    leaq    76(%rsp), %rsi
    movq    %rbx, %rcx
    cld
    rep movsb
    movq    %r15, %rcx
    shlq    $4, %rcx
    movq    %rax, (%r12, %rcx, 1)
    movq    %rbx, 8(%r12, %rcx, 1)
    incq    %r15
.L_lf_next:
    movq    %r14, %rcx
    leaq    32(%rsp), %rdx
    call    *__imp_FindNextFileA(%rip)
    testl   %eax, %eax
    jnz     .L_lf_loop
.L_lf_close:
    movq    %r14, %rcx
    call    *__imp_FindClose(%rip)
    movq    %r15, %rax
    xorq    %rdx, %rdx
    jmp     .L_lf_ret
.L_lf_full:
    movq    %r14, %rcx
    call    *__imp_FindClose(%rip)
    movq    %r15, %rax
    movq    $ERR_ARENAFULL, %rdx
    jmp     .L_lf_ret
.L_lf_empty:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    jmp     .L_lf_ret
.L_lf_err:
    xorq    %rax, %rax
    movq    $ERR_IO, %rdx
.L_lf_ret:
    addq    $4552, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_list_entries(%rdi = dir_ptr, %rsi = dir_len, %rdx = dst_ptr, %rcx = dst_cap) -> %rax = bytes_written
# Lists non-hidden directory entries (files and subdirectories) separated by '\n' via FindFirstFileA/FindNextFileA.
.global _fc_rt_fs_list_entries
_fc_rt_fs_list_entries:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $424, %rsp
    movq    %rdx, %r12              # dst_ptr
    movq    %rcx, %r13              # dst_cap
    xorq    %r15, %r15              # written = 0
    cmpq    $4080, %rsi
    ja      .L_le_ret
    leaq    384(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $'\\', (%rdi)
    movb    $'*', 1(%rdi)
    movb    $0, 2(%rdi)

    movq    %rbx, %rcx
    leaq    32(%rsp), %rdx          # WIN32_FIND_DATAA (cFileName at +44 -> 76(%rsp))
    call    *__imp_FindFirstFileA(%rip)
    cmpq    $INVALID_HANDLE, %rax
    je      .L_le_ret
    movq    %rax, %r14              # hFind
.L_le_loop:
    movzbl  76(%rsp), %eax
    testb   %al, %al
    jz      .L_le_next
    cmpb    $'.', %al               # skip ".", "..", and dotfiles
    je      .L_le_next
    leaq    76(%rsp), %rdi
    call    _fc_rt_strlen
    movq    %rax, %rbx              # nameLen
    movq    %r15, %rcx
    addq    %rbx, %rcx
    incq    %rcx                    # written + nameLen + 1 ('\n')
    cmpq    %r13, %rcx
    ja      .L_le_close
    leaq    (%r12, %r15, 1), %rdi
    leaq    76(%rsp), %rsi
    movq    %rbx, %rcx
    cld
    rep movsb
    movb    $'\n', (%rdi)
    addq    %rbx, %r15
    incq    %r15
.L_le_next:
    movq    %r14, %rcx
    leaq    32(%rsp), %rdx
    call    *__imp_FindNextFileA(%rip)
    testl   %eax, %eax
    jnz     .L_le_loop
.L_le_close:
    movq    %r14, %rcx
    call    *__imp_FindClose(%rip)
.L_le_ret:
    movq    %r15, %rax
    addq    $4520, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_mkdir_temp(%rdi = prefix_ptr, %rsi = prefix_len, %rdx = dst_ptr, %rcx = dst_len)
# -> (%rax = path_ptr, %rdx = path_len, %rcx = err)
.global _fc_rt_fs_mkdir_temp
_fc_rt_fs_mkdir_temp:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $1080, %rsp
    movq    %rdi, %r12
    movq    %rsi, %r13
    movq    %rdx, %r14
    movq    %rcx, %r15
    movq    $512, %rcx
    leaq    32(%rsp), %rdx
    call    *__imp_GetTempPathA(%rip)
    testl   %eax, %eax
    jz      .L_mt_err
    movl    %eax, %ebx              # baseLen
    leaq    32(%rsp), %rdi
    addq    %rbx, %rdi
    movq    %r12, %rsi
    movq    %r13, %rcx
    cld
    rep movsb
    addq    %r13, %rbx
    movq    $1, %rax
    lock xaddq %rax, _fc_tmp_seq(%rip)
    movq    %rax, %rdi
    leaq    32(%rsp), %rsi
    addq    %rbx, %rsi
    movq    $32, %rcx
    call    _fc_rt_format_uint
    addq    %rax, %rbx
    leaq    32(%rsp), %rcx
    movb    $0, (%rcx, %rbx, 1)
    xorq    %rdx, %rdx
    call    *__imp_CreateDirectoryA(%rip)
    testl   %eax, %eax
    jz      .L_mt_err
    cmpq    %r15, %rbx
    ja      .L_mt_full
    movq    %r14, %rdi
    leaq    32(%rsp), %rsi
    movq    %rbx, %rcx
    cld
    rep movsb
    movq    %r14, %rax
    movq    %rbx, %rdx
    xorq    %rcx, %rcx
    jmp     .L_mt_ret
.L_mt_full:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    movq    $ERR_ARENAFULL, %rcx
    jmp     .L_mt_ret
.L_mt_err:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    movq    $ERR_IO, %rcx
.L_mt_ret:
    addq    $1080, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_remove_all(%rdi = path_ptr, %rsi = path_len) -> %rax = err
.global _fc_rt_fs_remove_all
_fc_rt_fs_remove_all:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $40, %rsp
    cmpq    $4095, %rsi
    ja      .L_ra_err
    leaq    32(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)
    movq    %rbx, %rcx
    call    *__imp_GetFileAttributesA(%rip)
    cmpl    $-1, %eax
    je      .L_ra_ok
    andl    $FILE_ATTRIBUTE_DIRECTORY, %eax
    jnz     .L_ra_dir
    movq    %rbx, %rcx
    call    *__imp_DeleteFileA(%rip)
    jmp     .L_ra_ok
.L_ra_dir:
    movq    %rbx, %rcx
    call    *__imp_RemoveDirectoryA(%rip)
.L_ra_ok:
    xorq    %rax, %rax
    jmp     .L_ra_ret
.L_ra_err:
    movq    $ERR_IO, %rax
.L_ra_ret:
    addq    $4136, %rsp
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_exec_run(%rdi=exe_ptr, %rsi=exe_len, %rdx=args_ptr, %rcx=args_len, %r8=env_ptr, %r9=env_len,
#   stack: dir_ptr, dir_len, errbuf_ptr, errbuf_cap) -> (%rax=exit_code, %rdx=err_n, %rcx=err)
.global _fc_rt_exec_run
_fc_rt_exec_run:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    subq    $4336, %rsp             # STARTUPINFOA (104B at +80) + PROCESS_INFORMATION (24B at +192) + cmdline (4096B at +224)
    # Build command line: exe + " " + arg0 + " " + ...
    movq    %rdx, %r12              # args_ptr
    movq    %rcx, %r13              # args_len
    leaq    224(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    xorq    %r14, %r14
.L_ex_args:
    cmpq    %r13, %r14
    jae     .L_ex_launch
    movb    $' ', (%rdi)
    incq    %rdi
    movq    %r14, %rax
    shlq    $4, %rax
    movq    (%r12, %rax, 1), %rsi
    movq    8(%r12, %rax, 1), %rcx
    cld
    rep movsb
    incq    %r14
    jmp     .L_ex_args
.L_ex_launch:
    movb    $0, (%rdi)
    # Zero STARTUPINFOA (104 bytes) & PROCESS_INFORMATION (24 bytes)
    leaq    80(%rsp), %rdi
    xorl    %eax, %eax
    movq    $16, %rcx
    cld
    rep stosq
    movl    $104, 80(%rsp)          # cb = sizeof(STARTUPINFOA)

    # CreateProcessA(NULL, cmdline, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi)
    xorq    %rcx, %rcx
    movq    %rbx, %rdx
    xorq    %r8, %r8
    xorq    %r9, %r9
    movq    $0, 32(%rsp)            # bInheritHandles
    movq    $0, 40(%rsp)            # dwCreationFlags
    movq    $0, 48(%rsp)            # lpEnvironment
    movq    $0, 56(%rsp)            # lpCurrentDirectory
    leaq    80(%rsp), %rax
    movq    %rax, 64(%rsp)          # lpStartupInfo
    leaq    192(%rsp), %rax
    movq    %rax, 72(%rsp)          # lpProcessInformation
    call    *__imp_CreateProcessA(%rip)
    testl   %eax, %eax
    jz      .L_ex_fail

    movq    192(%rsp), %rcx         # hProcess
    movl    $INFINITE, %edx
    call    *__imp_WaitForSingleObject(%rip)

    movl    $0, 216(%rsp)           # exitCode
    movq    192(%rsp), %rcx
    leaq    216(%rsp), %rdx
    call    *__imp_GetExitCodeProcess(%rip)

    movq    192(%rsp), %rcx
    call    *__imp_CloseHandle(%rip)
    movq    200(%rsp), %rcx         # hThread
    call    *__imp_CloseHandle(%rip)

    movl    216(%rsp), %eax
    xorq    %rdx, %rdx
    xorq    %rcx, %rcx
    jmp     .L_ex_ret
.L_ex_fail:
    movq    $-1, %rax
    xorq    %rdx, %rdx
    movq    $ERR_EXEC, %rcx
.L_ex_ret:
    addq    $4336, %rsp
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# ---------------------------------------------------------------------------
# Safe FS, Env, and Exec/Proc capabilities on Windows x86_64 (100% kernel32.dll)

# _fc_rt_fs_exists(%rdi = path_ptr, %rsi = path_len) -> %rax (0/1)
.global _fc_rt_fs_exists
_fc_rt_fs_exists:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $40, %rsp               # 1 push + 4136 = 16B aligned; cpath at 32(%rsp)
    cmpq    $4095, %rsi
    ja      .L_fe_no
    leaq    32(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)
    movq    %rbx, %rcx
    call    *__imp_GetFileAttributesA(%rip)
    cmpl    $-1, %eax
    setne   %al
    movzbq  %al, %rax
    jmp     .L_fe_ret
.L_fe_no:
    xorq    %rax, %rax
.L_fe_ret:
    addq    $4136, %rsp
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_write_file2(%rdi=path_ptr, %rsi=path_len, %rdx=p1_ptr, %rcx=p1_len, %r8=p2_ptr, %r9=p2_len) -> %rax=err
.global _fc_rt_fs_write_file2
_fc_rt_fs_write_file2:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $88, %rsp               # 5 pushes (40B) + 4184B = 16B aligned
    movq    %rdx, %r12              # p1_ptr
    movq    %rcx, %r13              # p1_len
    movq    %r8, 64(%rsp)           # p2_ptr
    movq    %r9, 72(%rsp)           # p2_len
    cmpq    $4095, %rsi
    ja      .L_fw2_io
    leaq    80(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)

    movq    %rbx, %rcx
    movl    $GENERIC_WRITE, %edx
    xorq    %r8, %r8
    xorq    %r9, %r9
    movq    $CREATE_ALWAYS, 32(%rsp)
    movq    $FILE_ATTRIBUTE_NORMAL, 40(%rsp)
    movq    $0, 48(%rsp)
    call    *__imp_CreateFileA(%rip)
    cmpq    $INVALID_HANDLE, %rax
    je      .L_fw2_io
    movq    %rax, %r14

    movq    %r14, %rdi
    movq    %r12, %rsi
    movq    %r13, %rdx
    call    .L_win_write_all
    testq   %rax, %rax
    jnz     .L_fw2_close_err

    movq    %r14, %rdi
    movq    64(%rsp), %rsi
    movq    72(%rsp), %rdx
    call    .L_win_write_all
    testq   %rax, %rax
    jnz     .L_fw2_close_err

    movq    %r14, %rcx
    call    *__imp_FlushFileBuffers(%rip)
    movq    %r14, %rcx
    call    *__imp_CloseHandle(%rip)
    xorq    %rax, %rax
    jmp     .L_fw2_ret
.L_fw2_close_err:
    movq    %rax, %r15
    movq    %r14, %rcx
    call    *__imp_CloseHandle(%rip)
    movq    %r15, %rax
    jmp     .L_fw2_ret
.L_fw2_io:
    movq    $ERR_IO, %rax
.L_fw2_ret:
    addq    $4184, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_getwd(%rdi = dst_ptr, %rsi = dst_cap) -> (%rax = len, %rdx = err)
.global _fc_rt_getwd
_fc_rt_getwd:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    subq    $40, %rsp               # 1 push + 40B = 16B aligned
    movq    %rsi, %rbx
    testq   %rbx, %rbx
    jz      .L_wd_err
    movl    %ebx, %ecx              # nBufferLength
    movq    %rdi, %rdx              # lpBuffer
    call    *__imp_GetCurrentDirectoryA(%rip)
    testl   %eax, %eax
    jz      .L_wd_err
    movl    %eax, %eax
    cmpq    %rbx, %rax
    jae     .L_wd_err
    xorq    %rdx, %rdx
    jmp     .L_wd_ret
.L_wd_err:
    xorq    %rax, %rax
    movq    $ERR_IO, %rdx
.L_wd_ret:
    addq    $40, %rsp
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_file_size(%rdi = path_ptr, %rsi = path_len) -> (%rax = size_u64, %rdx = err)
.global _fc_rt_fs_file_size
_fc_rt_fs_file_size:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r14
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $80, %rsp               # 2 pushes (16B) + 4176B = 16B aligned; cpath at 72(%rsp), size at 56(%rsp)
    cmpq    $4095, %rsi
    ja      .L_fsz_io
    leaq    72(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)

    movq    %rbx, %rcx
    call    *__imp_GetFileAttributesA(%rip)
    cmpl    $-1, %eax
    je      .L_fsz_nf
    andl    $FILE_ATTRIBUTE_DIRECTORY, %eax
    jnz     .L_fsz_io

    movq    %rbx, %rcx
    movl    $GENERIC_READ, %edx
    movl    $(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), %r8d
    xorq    %r9, %r9
    movq    $OPEN_EXISTING, 32(%rsp)
    movq    $FILE_ATTRIBUTE_NORMAL, 40(%rsp)
    movq    $0, 48(%rsp)
    call    *__imp_CreateFileA(%rip)
    cmpq    $INVALID_HANDLE, %rax
    je      .L_fsz_io
    movq    %rax, %r14

    movq    $0, 56(%rsp)
    movq    %r14, %rcx
    leaq    56(%rsp), %rdx
    call    *__imp_GetFileSizeEx(%rip)
    movl    %eax, %ebx
    movq    %r14, %rcx
    call    *__imp_CloseHandle(%rip)
    testl   %ebx, %ebx
    jz      .L_fsz_io
    movq    56(%rsp), %rax
    xorq    %rdx, %rdx
    jmp     .L_fsz_ret
.L_fsz_nf:
    xorq    %rax, %rax
    movq    $ERR_NOTFOUND, %rdx
    jmp     .L_fsz_ret
.L_fsz_io:
    xorq    %rax, %rax
    movq    $ERR_IO, %rdx
.L_fsz_ret:
    addq    $4176, %rsp
    popq    %r14
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_read_file_at(%rdi=path_ptr, %rsi=path_len, %rdx=offset, %rcx=dst_ptr, %r8=dst_len)
# -> (%rax = bytes_read, %rdx = err)
.global _fc_rt_fs_read_file_at
_fc_rt_fs_read_file_at:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $88, %rsp               # 5 pushes (40B) + 4184B = 16B aligned
    movq    %rdx, %r15              # offset
    movq    %rcx, %r12              # dst_ptr
    movq    %r8, %r13               # dst_len
    cmpq    $4095, %rsi
    ja      .L_fra_io
    leaq    80(%rsp), %rbx
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)

    movq    %rbx, %rcx
    movl    $GENERIC_READ, %edx
    movl    $(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), %r8d
    xorq    %r9, %r9
    movq    $OPEN_EXISTING, 32(%rsp)
    movq    $FILE_ATTRIBUTE_NORMAL, 40(%rsp)
    movq    $0, 48(%rsp)
    call    *__imp_CreateFileA(%rip)
    cmpq    $INVALID_HANDLE, %rax
    je      .L_fra_nf
    movq    %rax, %r14

    # SetFilePointerEx(hFile, offset, NULL, FILE_BEGIN = 0)
    movq    %r14, %rcx
    movq    %r15, %rdx
    xorq    %r8, %r8
    xorq    %r9, %r9
    call    *__imp_SetFilePointerEx(%rip)
    testl   %eax, %eax
    jz      .L_fra_close_io

    xorq    %rbx, %rbx              # total read
.L_fra_loop:
    movq    %r13, %r8
    subq    %rbx, %r8
    jz      .L_fra_close_ok
    movl    $0, 64(%rsp)
    movq    %r14, %rcx
    leaq    (%r12, %rbx), %rdx
    leaq    64(%rsp), %r9
    movq    $0, 32(%rsp)
    call    *__imp_ReadFile(%rip)
    testl   %eax, %eax
    jz      .L_fra_close_io
    movl    64(%rsp), %eax
    testl   %eax, %eax
    jz      .L_fra_close_ok
    movl    %eax, %eax
    addq    %rax, %rbx
    jmp     .L_fra_loop
.L_fra_close_ok:
    movq    %r14, %rcx
    call    *__imp_CloseHandle(%rip)
    movq    %rbx, %rax
    xorq    %rdx, %rdx
    jmp     .L_fra_ret
.L_fra_close_io:
    movq    %r14, %rcx
    call    *__imp_CloseHandle(%rip)
.L_fra_io:
    xorq    %rax, %rax
    movq    $ERR_IO, %rdx
    jmp     .L_fra_ret
.L_fra_nf:
    xorq    %rax, %rax
    movq    $ERR_NOTFOUND, %rdx
.L_fra_ret:
    addq    $4184, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_exec_spawn(%rdi=bin_ptr, %rsi=bin_len, %rdx=args_ptr, %rcx=args_len) -> (%rax=handle, %rdx=err)
# Spawns child process with redirected stdin/stdout pipes stored in _fc_win_proc_table[0..7].
.global _fc_rt_exec_spawn
_fc_rt_exec_spawn:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $312, %rsp              # 5 pushes (40B) + 4408B = 16B aligned
    # Stack layout:
    #   0..31:   shadow space
    #   32..79:  CreateProcessA stack args (args 5..10)
    #   80..103: SECURITY_ATTRIBUTES (24B: nLength=24, lpSD=0, bInherit=1)
    #   104..135: pipes: 104=inR, 112=inW, 120=outR, 128=outW
    #   136..239: STARTUPINFOA (104B)
    #   240..263: PROCESS_INFORMATION (24B: hProcess, hThread, dwPID, dwTID)
    #   272..4367: cmdline[4096]
    movq    %rdx, %r12              # args_ptr
    movq    %rcx, %r13              # args_len

    # Find free slot in _fc_win_proc_table (8 slots * 32B)
    leaq    _fc_win_proc_table(%rip), %r15
    xorq    %r14, %r14
.L_sp_find:
    cmpq    $8, %r14
    jae     .L_sp_fail
    movq    %r14, %rax
    shlq    $5, %rax
    cmpq    $0, (%r15, %rax)
    je      .L_sp_got_slot
    incq    %r14
    jmp     .L_sp_find
.L_sp_got_slot:
    # Build command line: "\"<bin>\" arg0 arg1 ..."
    leaq    272(%rsp), %rbx
    movb    $'"', (%rbx)
    incq    %rbx
    movq    %rsi, %rcx
    cmpq    $3800, %rcx
    ja      .L_sp_fail
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $'"', (%rdi)
    incq    %rdi
    xorq    %rbx, %rbx
.L_sp_args:
    cmpq    %r13, %rbx
    jae     .L_sp_args_done
    movb    $' ', (%rdi)
    incq    %rdi
    movq    %rbx, %rax
    shlq    $4, %rax
    movq    (%r12, %rax), %rsi
    movq    8(%r12, %rax), %rcx
    cld
    rep movsb
    incq    %rbx
    jmp     .L_sp_args
.L_sp_args_done:
    movb    $0, (%rdi)

    # SECURITY_ATTRIBUTES { nLength: 24, lpSecurityDescriptor: NULL, bInheritHandle: TRUE }
    movl    $24, 80(%rsp)
    movl    $0, 84(%rsp)
    movq    $0, 88(%rsp)
    movl    $1, 96(%rsp)
    movl    $0, 100(%rsp)

    # CreatePipe(&inR, &inW, &sa, 0)
    leaq    104(%rsp), %rcx
    leaq    112(%rsp), %rdx
    leaq    80(%rsp), %r8
    xorq    %r9, %r9
    call    *__imp_CreatePipe(%rip)
    testl   %eax, %eax
    jz      .L_sp_fail

    # CreatePipe(&outR, &outW, &sa, 0)
    leaq    120(%rsp), %rcx
    leaq    128(%rsp), %rdx
    leaq    80(%rsp), %r8
    xorq    %r9, %r9
    call    *__imp_CreatePipe(%rip)
    testl   %eax, %eax
    jz      .L_sp_close_in

    # Ensure parent ends (inW, outR) are NOT inherited by child
    movq    112(%rsp), %rcx
    movl    $1, %edx                # HANDLE_FLAG_INHERIT
    xorl    %r8d, %r8d
    call    *__imp_SetHandleInformation(%rip)
    movq    120(%rsp), %rcx
    movl    $1, %edx
    xorl    %r8d, %r8d
    call    *__imp_SetHandleInformation(%rip)

    # Zero STARTUPINFOA (104B at 136(%rsp)) + PROCESS_INFORMATION (24B at 240(%rsp))
    leaq    136(%rsp), %rdi
    xorl    %eax, %eax
    movq    $16, %rcx
    cld
    rep stosq
    movl    $104, 136(%rsp)         # si.cb = 104
    movl    $0x100, 196(%rsp)       # si.dwFlags = STARTF_USESTDHANDLES (offset 60)
    movq    104(%rsp), %rax
    movq    %rax, 216(%rsp)         # si.hStdInput = inR (offset 80)
    movq    128(%rsp), %rax
    movq    %rax, 224(%rsp)         # si.hStdOutput = outW (offset 88)
    movq    _fc_win_stderr(%rip), %rax
    movq    %rax, 232(%rsp)         # si.hStdError (offset 96)

    # CreateProcessA(NULL, cmdline, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi)
    xorq    %rcx, %rcx
    leaq    272(%rsp), %rdx
    xorq    %r8, %r8
    xorq    %r9, %r9
    movq    $1, 32(%rsp)            # bInheritHandles = TRUE
    movq    $0, 40(%rsp)            # dwCreationFlags = 0
    movq    $0, 48(%rsp)            # lpEnvironment = NULL
    movq    $0, 56(%rsp)            # lpCurrentDirectory = NULL
    leaq    136(%rsp), %rax
    movq    %rax, 64(%rsp)          # lpStartupInfo
    leaq    240(%rsp), %rax
    movq    %rax, 72(%rsp)          # lpProcessInformation
    call    *__imp_CreateProcessA(%rip)
    testl   %eax, %eax
    jz      .L_sp_close_all

    # Close child-side pipe ends and child thread handle
    movq    104(%rsp), %rcx
    call    *__imp_CloseHandle(%rip)
    movq    128(%rsp), %rcx
    call    *__imp_CloseHandle(%rip)
    movq    248(%rsp), %rcx         # pi.hThread
    call    *__imp_CloseHandle(%rip)

    # Store (hProcess, inW, outR) into slot r14
    movq    %r14, %rax
    shlq    $5, %rax
    movq    240(%rsp), %rcx         # hProcess
    movq    %rcx, 0(%r15, %rax)
    movq    112(%rsp), %rcx         # inW
    movq    %rcx, 8(%r15, %rax)
    movq    120(%rsp), %rcx         # outR
    movq    %rcx, 16(%r15, %rax)

    leaq    1(%r14), %rax           # 1-based Proc handle
    xorq    %rdx, %rdx
    jmp     .L_sp_ret
.L_sp_close_all:
    movq    120(%rsp), %rcx
    call    *__imp_CloseHandle(%rip)
    movq    128(%rsp), %rcx
    call    *__imp_CloseHandle(%rip)
.L_sp_close_in:
    movq    104(%rsp), %rcx
    call    *__imp_CloseHandle(%rip)
    movq    112(%rsp), %rcx
    call    *__imp_CloseHandle(%rip)
.L_sp_fail:
    xorq    %rax, %rax
    movq    $ERR_EXEC, %rdx
.L_sp_ret:
    addq    $4408, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_proc_write(%rdi = handle, %rsi = ptr, %rdx = len) -> %rax = err
.global _fc_rt_proc_write
_fc_rt_proc_write:
    cmpq    $1, %rdi
    jb      .L_pw_closed
    cmpq    $8, %rdi
    ja      .L_pw_closed
    decq    %rdi
    shlq    $5, %rdi
    leaq    _fc_win_proc_table(%rip), %rax
    movq    8(%rax, %rdi), %rcx     # hStdinW
    testq   %rcx, %rcx
    jz      .L_pw_closed
    movq    %rcx, %rdi
    jmp     .L_win_write_all
.L_pw_closed:
    movq    $ERR_CLOSED, %rax
    ret

# _fc_rt_proc_read_nb(%rdi = handle, %rsi = dst_ptr, %rdx = dst_cap) -> (%rax = n, %rdx = err)
.global _fc_rt_proc_read_nb
_fc_rt_proc_read_nb:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    subq    $72, %rsp               # 3 pushes (24B) + 72B = 16B aligned
    cmpq    $1, %rdi
    jb      .L_pr_closed
    cmpq    $8, %rdi
    ja      .L_pr_closed
    decq    %rdi
    shlq    $5, %rdi
    leaq    _fc_win_proc_table(%rip), %rax
    movq    16(%rax, %rdi), %rbx    # hStdoutR
    testq   %rbx, %rbx
    jz      .L_pr_closed
    movq    %rsi, %r12              # dst_ptr
    movq    %rdx, %r13              # dst_cap
    testq   %r13, %r13
    jz      .L_pr_zero

    # PeekNamedPipe(hStdoutR, NULL, 0, NULL, &avail, NULL)
    movl    $0, 56(%rsp)
    movq    %rbx, %rcx
    xorq    %rdx, %rdx
    xorq    %r8, %r8
    xorq    %r9, %r9
    leaq    56(%rsp), %rax
    movq    %rax, 32(%rsp)
    movq    $0, 40(%rsp)
    call    *__imp_PeekNamedPipe(%rip)
    testl   %eax, %eax
    jz      .L_pr_eof
    movl    56(%rsp), %eax
    testl   %eax, %eax
    jz      .L_pr_zero
    movl    %eax, %eax
    cmpq    %r13, %rax
    jbe     .L_pr_do_read
    movq    %r13, %rax
.L_pr_do_read:
    movl    $0, 60(%rsp)
    movq    %rbx, %rcx
    movq    %r12, %rdx
    movq    %rax, %r8
    leaq    60(%rsp), %r9
    movq    $0, 32(%rsp)
    call    *__imp_ReadFile(%rip)
    testl   %eax, %eax
    jz      .L_pr_eof
    movl    60(%rsp), %eax
    movl    %eax, %eax
    xorq    %rdx, %rdx
    jmp     .L_pr_ret
.L_pr_zero:
    xorq    %rax, %rax
    xorq    %rdx, %rdx
    jmp     .L_pr_ret
.L_pr_eof:
    xorq    %rax, %rax
    movq    $ERR_EOF, %rdx
    jmp     .L_pr_ret
.L_pr_closed:
    xorq    %rax, %rax
    movq    $ERR_CLOSED, %rdx
.L_pr_ret:
    addq    $72, %rsp
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_proc_poll(%rdi = handle, %rsi = timeout_ms, %rdx = with_stdin) -> (%rax = in_ready, %rdx = proc_ready)
.global _fc_rt_proc_poll
_fc_rt_proc_poll:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    subq    $64, %rsp               # 4 pushes (32B) + 64B = 16B aligned
    xorq    %rbx, %rbx              # hStdoutR (0 if invalid)
    cmpq    $1, %rdi
    jb      .L_pp_no_proc
    cmpq    $8, %rdi
    ja      .L_pp_no_proc
    decq    %rdi
    shlq    $5, %rdi
    leaq    _fc_win_proc_table(%rip), %rax
    movq    16(%rax, %rdi), %rbx
.L_pp_no_proc:
    movq    %rsi, %r12              # remaining timeout_ms
    movq    %rdx, %r13              # with_stdin
.L_pp_loop:
    xorq    %r14, %r14              # bit0 = in_ready, bit1 = proc_ready
    # 1. Check pipe availability non-blocking via PeekNamedPipe
    testq   %rbx, %rbx
    jz      .L_pp_chk_in
    movl    $0, 56(%rsp)
    movq    %rbx, %rcx
    xorq    %rdx, %rdx
    xorq    %r8, %r8
    xorq    %r9, %r9
    leaq    56(%rsp), %rax
    movq    %rax, 32(%rsp)
    movq    $0, 40(%rsp)
    call    *__imp_PeekNamedPipe(%rip)
    testl   %eax, %eax
    jz      .L_pp_proc_rdy          # broken pipe -> wake caller to observe EOF
    cmpl    $0, 56(%rsp)
    je      .L_pp_chk_in
.L_pp_proc_rdy:
    orq     $2, %r14
.L_pp_chk_in:
    # 2. Check stdin (WaitForSingleObject with 0ms if proc already ready, else min(rem, 10ms))
    testq   %r13, %r13
    jz      .L_pp_after_in
    xorq    %rdx, %rdx
    testq   %r14, %r14
    jnz     .L_pp_wait_in
    movq    %r12, %rdx
    cmpq    $10, %rdx
    jbe     .L_pp_wait_in
    movq    $10, %rdx
.L_pp_wait_in:
    subq    %rdx, %r12
    movq    _fc_win_stdin(%rip), %rcx
    call    *__imp_WaitForSingleObject(%rip)
    cmpl    $WAIT_OBJECT_0, %eax
    jne     .L_pp_after_in
    orq     $1, %r14
.L_pp_after_in:
    testq   %r14, %r14
    jnz     .L_pp_done
    testq   %r12, %r12
    jz      .L_pp_done
    # If with_stdin == 0, sleep up to 10ms before next PeekNamedPipe
    testq   %r13, %r13
    jnz     .L_pp_loop
    movq    %r12, %rcx
    cmpq    $10, %rcx
    jbe     .L_pp_sleep
    movq    $10, %rcx
.L_pp_sleep:
    subq    %rcx, %r12
    call    *__imp_Sleep(%rip)
    jmp     .L_pp_loop
.L_pp_done:
    movq    %r14, %rax
    andq    $1, %rax
    movq    %r14, %rdx
    shrq    $1, %rdx
    addq    $64, %rsp
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_proc_close(%rdi = handle)
.global _fc_rt_proc_close
_fc_rt_proc_close:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    subq    $40, %rsp               # 1 push + 40B = 16B aligned
    cmpq    $1, %rdi
    jb      .L_pc_ret
    cmpq    $8, %rdi
    ja      .L_pc_ret
    decq    %rdi
    shlq    $5, %rdi
    leaq    _fc_win_proc_table(%rip), %rbx
    addq    %rdi, %rbx
    movq    8(%rbx), %rcx
    testq   %rcx, %rcx
    jz      .L_pc_c2
    movq    $0, 8(%rbx)
    call    *__imp_CloseHandle(%rip)
.L_pc_c2:
    movq    16(%rbx), %rcx
    testq   %rcx, %rcx
    jz      .L_pc_c3
    movq    $0, 16(%rbx)
    call    *__imp_CloseHandle(%rip)
.L_pc_c3:
    movq    0(%rbx), %rcx
    testq   %rcx, %rcx
    jz      .L_pc_ret
    movq    $0, 0(%rbx)
    pushq   %rcx
    subq    $40, %rsp
    xorl    %edx, %edx
    call    *__imp_TerminateProcess(%rip)
    addq    $40, %rsp
    popq    %rcx
    call    *__imp_CloseHandle(%rip)
.L_pc_ret:
    addq    $40, %rsp
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_fs_mkdir_all(%rdi = path_ptr, %rsi = path_len) -> %rax = err
.global _fc_rt_fs_mkdir_all
_fc_rt_fs_mkdir_all:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    subq    $4096, %rsp
    movq    $0, 0(%rsp)
    subq    $48, %rsp               # 4 pushes (32B) + 4144B = 16B aligned; cpath at 32(%rsp)
    testq   %rsi, %rsi
    jz      .L_wma_ok
    cmpq    $4095, %rsi
    ja      .L_wma_err
    movq    %rsi, %r12              # len
    leaq    32(%rsp), %rbx          # cpath
    movq    %rsi, %rcx
    movq    %rdi, %rsi
    movq    %rbx, %rdi
    cld
    rep movsb
    movb    $0, (%rdi)

    movq    $1, %r13
.L_wma_loop:
    cmpq    %r12, %r13
    jae     .L_wma_final
    movzbl  (%rbx, %r13), %r14d
    cmpl    $'/', %r14d
    je      .L_wma_sep
    cmpl    $'\\', %r14d
    jne     .L_wma_next
.L_wma_sep:
    # Skip drive root like "C:/" or "C:\"
    cmpq    $2, %r13
    jne     .L_wma_mk_seg
    cmpb    $':', 1(%rbx)
    je      .L_wma_next
.L_wma_mk_seg:
    movb    $0, (%rbx, %r13)
    movq    %rbx, %rcx
    xorq    %rdx, %rdx
    call    *__imp_CreateDirectoryA(%rip)
    testl   %eax, %eax
    jnz     .L_wma_restore
    movq    %rbx, %rcx
    call    *__imp_GetFileAttributesA(%rip)
    cmpl    $-1, %eax
    je      .L_wma_err
    andl    $FILE_ATTRIBUTE_DIRECTORY, %eax
    jz      .L_wma_err
.L_wma_restore:
    movb    %r14b, (%rbx, %r13)
.L_wma_next:
    incq    %r13
    jmp     .L_wma_loop
.L_wma_final:
    movq    %rbx, %rcx
    xorq    %rdx, %rdx
    call    *__imp_CreateDirectoryA(%rip)
    testl   %eax, %eax
    jnz     .L_wma_ok
    movq    %rbx, %rcx
    call    *__imp_GetFileAttributesA(%rip)
    cmpl    $-1, %eax
    je      .L_wma_err
    andl    $FILE_ATTRIBUTE_DIRECTORY, %eax
    jnz     .L_wma_ok
.L_wma_err:
    movq    $ERR_IO, %rax
    jmp     .L_wma_ret
.L_wma_ok:
    xorq    %rax, %rax
.L_wma_ret:
    addq    $4144, %rsp
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

.section .rodata
.L_panic_prefix: .ascii "panic: "
.L_panic_bounds: .ascii "index out of bounds"
.L_panic_div0:   .ascii "division by zero"
.L_panic_at:     .ascii "panic at "
.L_panic_colon:  .ascii ":"
.L_panic_idx:    .ascii ": index "
.L_panic_oor:    .ascii " out of range [0.."
.L_panic_rbr:    .ascii "]\n"
.L_panic_bt:     .ascii "backtrace:\n"
.L_panic_frame:  .ascii "  #"
.L_panic_hex:    .ascii " 0x"
.L_hex_digits:   .ascii "0123456789abcdef"
.L_err_prefix:   .ascii "error: "
.L_err_msg_io:   .ascii "i/o error\n"
.L_err_msg_nf:   .ascii "not found"
.L_nl:           .ascii "\n"

.section .bss
.balign 8
.global _fc_rt_argc
.global _fc_rt_argv
.global _fc_rt_envp
.global _fc_rt_stderr_written
_fc_rt_argc:           .skip 8
_fc_rt_argv:           .skip 8
_fc_rt_envp:           .skip 8
_fc_rt_stderr_written: .skip 8
_fc_win_stdin:         .skip 8
_fc_win_stdout:        .skip 8
_fc_win_stderr:        .skip 8
_fc_win_qpc_freq:      .skip 8
_fc_win_argv_ptr:      .skip (MAX_WIN_ARGS * 8)
_fc_win_argv_len:      .skip (MAX_WIN_ARGS * 8)
_fc_term_orig:         .skip 8
_fc_term_out_orig:     .skip 8
.balign 16
_fc_win_proc_table:    .skip 256
.global _fc_sim_active
_fc_sim_active:        .skip 8
_fc_sim_mono_ns:       .skip 8
_fc_sim_unix_ns:       .skip 8
_fc_sim_seed:          .skip 8
_fc_sim_rng_state:     .skip 8
_fc_sim_chaos_permille: .skip 8
_fc_sim_latency_ns:    .skip 8
_fc_sim_net_ops:       .skip 8
_fc_sim_fault_count:   .skip 8
_fc_ambient_state:     .skip 8
_fc_ambient_deadline:  .skip 8
_fc_tmp_seq:           .skip 8
_fc_win_env_block:     .skip 8
