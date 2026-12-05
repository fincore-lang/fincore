# runtime/windows_amd64/net.s — zero-CRT Windows x86_64 Context, Console Ctrl+C Signals,
# and non-blocking interruptible TCP/UDP networking over ws2_32.dll + kernel32.dll.

.text

.equ AF_INET,          2
.equ SOCK_STREAM,      1
.equ SOCK_DGRAM,       2
.equ SOL_SOCKET,       0xFFFF
.equ SO_REUSEADDR,     0x0004
.equ SO_ERROR,         0x1007
.equ FIONBIO,          0x8004667E
.equ SD_SEND,          1
.equ POLLRDNORM,       0x0100
.equ POLLWRNORM,       0x0010
.equ WSAEWOULDBLOCK,   10035
.equ WSAEINPROGRESS,   10036
.equ WSAEINTR,         10004
.equ INVALID_SOCKET,   -1

.equ ERR_NIL,          0
.equ ERR_EOF,          1
.equ ERR_TIMEOUT,      2
.equ ERR_CANCELLED,    3
.equ ERR_ZEROWRITE,    4
.equ ERR_CLOSED,       5
.equ ERR_IO,           6

.equ CTX_POOL_CAP,     64

# ---------------------------------------------------------------------------
# Lazy WSAStartup(0x0202)
.L_wsa_ensure:
    cmpq    $0, _fc_wsa_inited(%rip)
    jne     .L_wsa_ok
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $448, %rsp              # 32B shadow + WSADATA (408 bytes)
    movq    $0x0202, %rcx
    leaq    32(%rsp), %rdx
    call    *__imp_WSAStartup(%rip)
    movq    $1, _fc_wsa_inited(%rip)
    addq    $448, %rsp
    popq    %rbp
.L_wsa_ok:
    ret

# ---------------------------------------------------------------------------
# Context & Cancellation (same 16-byte fc_ctx_state layout as Linux)

.global _fc_rt_new_ctx
_fc_rt_new_ctx:
    pushq   %rbx
    leaq    _fc_ctx_pool(%rip), %rbx
    xorq    %rcx, %rcx
.L_nc_find:
    cmpq    $CTX_POOL_CAP, %rcx
    jae     .L_nc_none
    xorl    %eax, %eax
    movl    $1, %edx
    lock cmpxchgl %edx, 12(%rbx)
    je      .L_nc_got
    addq    $16, %rbx
    incq    %rcx
    jmp     .L_nc_find
.L_nc_got:
    movl    $0, 0(%rbx)             # cancelled = 0
    movl    $-1, 4(%rbx)
    movl    $-1, 8(%rbx)
    movq    %rbx, %rax
    popq    %rbx
    ret
.L_nc_none:
    xorq    %rax, %rax
    popq    %rbx
    ret

.global _fc_rt_ctx_cancel_state
_fc_rt_ctx_cancel_state:
    testq   %rdi, %rdi
    jz      .L_ccs_done
    movl    $1, %eax
    xchgl   %eax, 0(%rdi)
.L_ccs_done:
    ret

.global _fc_rt_cancel_fn
_fc_rt_cancel_fn:
    pushq   %rbp
    movq    %rsp, %rbp
    movq    %r12, %rdi
    call    _fc_rt_ctx_cancel_state
    popq    %rbp
    ret

.global _fc_rt_ctx_err
_fc_rt_ctx_err:
    testq   %rdi, %rdi
    jz      .L_ce_dl
    movl    0(%rdi), %eax
    testl   %eax, %eax
    jz      .L_ce_dl
    movq    $ERR_CANCELLED, %rax
    ret
.L_ce_dl:
    testq   %rsi, %rsi
    jz      .L_ce_ok
    pushq   %rsi
    call    _fc_rt_clock_now
    popq    %rsi
    cmpq    %rsi, %rax
    jb      .L_ce_ok
    movq    $ERR_TIMEOUT, %rax
    ret
.L_ce_ok:
    xorq    %rax, %rax
    ret

.global _fc_rt_ctx_done
_fc_rt_ctx_done:
    call    _fc_rt_ctx_err
    testq   %rax, %rax
    setne   %al
    movzbq  %al, %rax
    ret

.global _fc_rt_ctx_with_timeout
_fc_rt_ctx_with_timeout:
    pushq   %rdi
    pushq   %rsi
    call    _fc_rt_clock_now
    popq    %rsi
    popq    %rdi
    addq    %rsi, %rax
    testq   %rax, %rax
    jnz     .L_cwt_nz
    movq    $1, %rax
.L_cwt_nz:
    testq   %rdi, %rdi
    jz      .L_cwt_ret
    cmpq    %rdi, %rax
    jbe     .L_cwt_ret
    movq    %rdi, %rax
.L_cwt_ret:
    ret

# Win64 Console Ctrl+C Handler (Win64 ABI: %rcx = dwCtrlType -> %eax = TRUE)
.L_win_ctrl_handler:
    pushq   %rbp
    movq    %rsp, %rbp
    movq    _fc_sig_ctx(%rip), %rdi
    call    _fc_rt_ctx_cancel_state
    movl    $1, %eax                # TRUE (handled)
    popq    %rbp
    ret

# _fc_rt_sig_notify(%rdi = sig_mask) -> (%rax = state_ptr, %rdx = cancel_fn, %rcx = cancel_env)
.global _fc_rt_sig_notify
_fc_rt_sig_notify:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    subq    $40, %rsp
    call    _fc_rt_new_ctx
    movq    %rax, %rbx
    movq    %rbx, _fc_sig_ctx(%rip)
    leaq    .L_win_ctrl_handler(%rip), %rcx
    movq    $1, %rdx                # Add = TRUE
    call    *__imp_SetConsoleCtrlHandler(%rip)
    movq    %rbx, %rax
    leaq    _fc_rt_cancel_fn(%rip), %rdx
    movq    %rbx, %rcx
    addq    $40, %rsp
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_sig_cancel_scope(%rdi = sig_mask) -> %rax = state_ptr
.global _fc_rt_sig_cancel_scope
_fc_rt_sig_cancel_scope:
    call    _fc_rt_sig_notify
    pushq   %rax
    movq    %rax, %rdi
    xorq    %rsi, %rsi
    call    _fc_rt_ambient_set
    popq    %rax
    ret

# ---------------------------------------------------------------------------
# IPv4:Port parser ("127.0.0.1:8080", "0.0.0.0:0", "localhost:8080")
# Input: %rdi = ptr, %rsi = len -> %eax = ipv4_be, %edx = port_be, %rcx = ok (1/0)
.L_parse_ipv4_port:
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    movq    %rdi, %r8
    movq    %rsi, %r9
    # Find ':'
    xorq    %r10, %r10
.L_pip_colon:
    cmpq    %r9, %r10
    jae     .L_pip_bad
    cmpb    $':', (%r8, %r10, 1)
    je      .L_pip_found
    incq    %r10
    jmp     .L_pip_colon
.L_pip_found:
    # Parse port (%r8 + %r10 + 1 .. %r9)
    leaq    1(%r8, %r10, 1), %r11
    movq    %r9, %rcx
    subq    %r10, %rcx
    decq    %rcx
    jz      .L_pip_bad
    xorq    %r12, %r12              # port
.L_pip_port:
    movzbq  (%r11), %rax
    subq    $'0', %rax
    cmpq    $9, %rax
    ja      .L_pip_bad
    imulq   $10, %r12, %r12
    addq    %rax, %r12
    incq    %r11
    decq    %rcx
    jnz     .L_pip_port
    cmpq    $65535, %r12
    ja      .L_pip_bad
    # Swap port to big-endian u16
    movq    %r12, %rdx
    movq    %r12, %rax
    shrq    $8, %rax
    shlq    $8, %rdx
    orq     %rax, %rdx
    andq    $0xFFFF, %rdx           # %rdx = port_be

    # Check empty host or "localhost"
    testq   %r10, %r10
    jz      .L_pip_any
    cmpq    $9, %r10
    jne     .L_pip_octets
    movq    %r8, %rdi
    movq    $9, %rsi
    leaq    .L_localhost(%rip), %r13
    pushq   %rdx
    movq    %r13, %rdx
    movq    $9, %rcx
    call    _fc_rt_bytes_eq
    popq    %rdx
    testq   %rax, %rax
    jz      .L_pip_octets
    movl    $0x0100007F, %eax       # 127.0.0.1 in network byte order
    movq    $1, %rcx
    jmp     .L_pip_ret
.L_pip_any:
    xorl    %eax, %eax
    movq    $1, %rcx
    jmp     .L_pip_ret
.L_pip_octets:
    xorl    %eax, %eax              # result ip
    xorq    %rbx, %rbx              # pos
    xorq    %r13, %r13              # octet index (0..3)
.L_pip_oct_loop:
    xorq    %r14, %r14              # octet val
    xorq    %rcx, %rcx              # digit count
.L_pip_dig:
    cmpq    %r10, %rbx
    jae     .L_pip_oct_end
    movzbq  (%r8, %rbx, 1), %r11
    cmpb    $'.', %r11b
    je      .L_pip_oct_end
    subq    $'0', %r11
    cmpq    $9, %r11
    ja      .L_pip_bad
    imulq   $10, %r14, %r14
    addq    %r11, %r14
    incq    %rbx
    incq    %rcx
    jmp     .L_pip_dig
.L_pip_oct_end:
    testq   %rcx, %rcx
    jz      .L_pip_bad
    cmpq    $255, %r14
    ja      .L_pip_bad
    movq    %r13, %rcx
    shlq    $3, %rcx
    shlq    %cl, %r14
    orq     %r14, %rax
    incq    %r13
    cmpq    $4, %r13
    je      .L_pip_oct_done
    cmpq    %r10, %rbx
    jae     .L_pip_bad
    incq    %rbx                    # skip '.'
    jmp     .L_pip_oct_loop
.L_pip_oct_done:
    cmpq    %r10, %rbx
    jne     .L_pip_bad
    movq    $1, %rcx
    jmp     .L_pip_ret
.L_pip_bad:
    xorl    %eax, %eax
    xorl    %edx, %edx
    xorq    %rcx, %rcx
.L_pip_ret:
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    ret

# Interruptible WSAPoll wait: %rdi = sock, %rsi = events (POLLRDNORM/POLLWRNORM), %rdx = ctx_state, %rcx = deadline
# -> %rax = 0 (ready) or ERR_TIMEOUT/ERR_CANCELLED/ERR_IO
.L_wsapoll_wait:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    subq    $64, %rsp               # WSAPOLLFD (16 bytes at +32)
    movq    %rdi, %rbx              # sock
    movq    %rsi, %r12              # events
    movq    %rdx, %r13              # ctx_state
    movq    %rcx, %r14              # deadline
.L_wp_loop:
    movq    %r13, %rdi
    movq    %r14, %rsi
    call    _fc_rt_ctx_err
    testq   %rax, %rax
    jnz     .L_wp_ret

    movq    %rbx, 32(%rsp)          # fd = sock
    movw    %r12w, 40(%rsp)         # events
    movw    $0, 42(%rsp)            # revents = 0

    leaq    32(%rsp), %rcx          # fdArray
    movq    $1, %rdx                # fds = 1
    movq    $50, %r8                # timeout = 50ms (so cancellation is responsive)
    call    *__imp_WSAPoll(%rip)
    testl   %eax, %eax
    jg      .L_wp_ready
    jz      .L_wp_loop
    movq    $ERR_IO, %rax
    jmp     .L_wp_ret
.L_wp_ready:
    xorq    %rax, %rax
.L_wp_ret:
    addq    $64, %rsp
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# ---------------------------------------------------------------------------
# TCP Listener / Accept / Dial / UDP / Conn I/O (ws2_32.dll)

# _fc_rt_net_listen_tcp(%rdi = addr_ptr, %rsi = addr_len) -> (%rax = sock, %rdx = packed_ip_port, %rcx = err)
.global _fc_rt_net_listen_tcp
_fc_rt_net_listen_tcp:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    subq    $80, %rsp               # sockaddr_in (16B at +40), namelen (4B at +56), opt (4B at +60)
    pushq   %rdi
    pushq   %rsi
    call    .L_wsa_ensure
    popq    %rsi
    popq    %rdi
    call    .L_parse_ipv4_port
    testq   %rcx, %rcx
    jz      .L_lt_err
    movw    $AF_INET, 40(%rsp)
    movw    %dx, 42(%rsp)
    movl    %eax, 44(%rsp)
    movq    $0, 48(%rsp)

    movq    $AF_INET, %rcx
    movq    $SOCK_STREAM, %rdx
    xorq    %r8, %r8
    call    *__imp_socket(%rip)
    cmpq    $INVALID_SOCKET, %rax
    je      .L_lt_err
    movq    %rax, %rbx              # sock

    movl    $1, 60(%rsp)
    movq    %rbx, %rcx
    movq    $SOL_SOCKET, %rdx
    movq    $SO_REUSEADDR, %r8
    leaq    60(%rsp), %r9
    movq    $4, 32(%rsp)
    call    *__imp_setsockopt(%rip)

    movq    %rbx, %rcx
    leaq    40(%rsp), %rdx
    movq    $16, %r8
    call    *__imp_bind(%rip)
    testl   %eax, %eax
    jnz     .L_lt_close_err

    movq    %rbx, %rcx
    movq    $128, %rdx
    call    *__imp_listen(%rip)
    testl   %eax, %eax
    jnz     .L_lt_close_err

    # Non-blocking mode
    movl    $1, 60(%rsp)
    movq    %rbx, %rcx
    movq    $FIONBIO, %rdx
    leaq    60(%rsp), %r8
    call    *__imp_ioctlsocket(%rip)

    # Read actual bound addr/port via getsockname
    movl    $16, 56(%rsp)
    movq    %rbx, %rcx
    leaq    40(%rsp), %rdx
    leaq    56(%rsp), %r8
    call    *__imp_getsockname(%rip)

    movl    44(%rsp), %edx          # ipv4_be (low 32)
    movzwq  42(%rsp), %rax          # port_be
    shlq    $32, %rax
    orq     %rax, %rdx
    movq    %rbx, %rax
    xorq    %rcx, %rcx
    jmp     .L_lt_ret
.L_lt_close_err:
    movq    %rbx, %rcx
    call    *__imp_closesocket(%rip)
.L_lt_err:
    movq    $-1, %rax
    xorq    %rdx, %rdx
    movq    $ERR_IO, %rcx
.L_lt_ret:
    addq    $80, %rsp
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_listener_addr(%rdi = packed_ip_port, %rsi = dst_ptr, %rdx = dst_len) -> (%rax = str_ptr, %rdx = str_len)
.global _fc_rt_listener_addr
_fc_rt_listener_addr:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $88, %rsp               # 32B shadow + 48B tmp buf at +32 + 8B align
    movq    %rdi, %rbx              # low32 = ip_be, bits 32..47 = port_be
    movq    %rsi, %r14              # caller dst_ptr
    movq    %rdx, %r15              # caller dst_len
    leaq    32(%rsp), %r12          # tmp buf
    xorq    %r13, %r13              # pos
    # Format 4 octets
    xorq    %rcx, %rcx
.L_la_oct:
    pushq   %rcx
    movq    %rbx, %rdi
    shlq    $3, %rcx
    shrq    %cl, %rdi
    andq    $0xFF, %rdi
    leaq    (%r12, %r13, 1), %rsi
    movq    $8, %rcx
    call    _fc_rt_format_uint
    addq    %rax, %r13
    popq    %rcx
    incq    %rcx
    cmpq    $4, %rcx
    je      .L_la_port
    movb    $'.', (%r12, %r13, 1)
    incq    %r13
    jmp     .L_la_oct
.L_la_port:
    movb    $':', (%r12, %r13, 1)
    incq    %r13
    movq    %rbx, %rax
    shrq    $32, %rax
    andq    $0xFFFF, %rax
    # Swap BE -> host u16
    movq    %rax, %rdi
    shrq    $8, %rdi
    shlq    $8, %rax
    orq     %rax, %rdi
    andq    $0xFFFF, %rdi
    leaq    (%r12, %r13, 1), %rsi
    movq    $8, %rcx
    call    _fc_rt_format_uint
    addq    %rax, %r13
    # Copy min(pos, dst_len) into caller dst
    movq    %r13, %rcx
    cmpq    %r15, %rcx
    jbe     .L_la_copy
    movq    %r15, %rcx
.L_la_copy:
    movq    %rcx, %rdx
    movq    %r14, %rdi
    movq    %r12, %rsi
    cld
    rep movsb
    movq    %r14, %rax
    addq    $88, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_listener_accept(%rdi = lsock, %rsi = ctx_state, %rdx = deadline) -> (%rax = csock, %rdx = err)
.global _fc_rt_listener_accept
_fc_rt_listener_accept:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    subq    $56, %rsp
    movq    %rdi, %rbx              # lsock
    movq    %rsi, %r12              # ctx_state
    movq    %rdx, %r13              # deadline
.L_acc_loop:
    movq    %r12, %rdi
    movq    %r13, %rsi
    call    _fc_rt_ctx_err
    testq   %rax, %rax
    jnz     .L_acc_err

    movq    %rbx, %rcx
    xorq    %rdx, %rdx
    xorq    %r8, %r8
    call    *__imp_accept(%rip)
    cmpq    $INVALID_SOCKET, %rax
    jne     .L_acc_got

    call    *__imp_WSAGetLastError(%rip)
    cmpl    $WSAEWOULDBLOCK, %eax
    je      .L_acc_wait
    cmpl    $WSAEINTR, %eax
    je      .L_acc_loop
    movq    $ERR_IO, %rax
    jmp     .L_acc_err
.L_acc_wait:
    movq    %rbx, %rdi
    movq    $POLLRDNORM, %rsi
    movq    %r12, %rdx
    movq    %r13, %rcx
    call    .L_wsapoll_wait
    testq   %rax, %rax
    jz      .L_acc_loop
    jmp     .L_acc_err
.L_acc_got:
    movq    %rax, %rbx
    movl    $1, 40(%rsp)
    movq    %rbx, %rcx
    movq    $FIONBIO, %rdx
    leaq    40(%rsp), %r8
    call    *__imp_ioctlsocket(%rip)
    movq    %rbx, %rax
    xorq    %rdx, %rdx
    jmp     .L_acc_ret
.L_acc_err:
    movq    %rax, %rdx
    movq    $-1, %rax
.L_acc_ret:
    addq    $56, %rsp
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_net_dial_tcp(%rdi = ctx_state, %rsi = deadline, %rdx = addr_ptr, %rcx = addr_len) -> (%rax = sock, %rdx = err)
.global _fc_rt_net_dial_tcp
_fc_rt_net_dial_tcp:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    subq    $88, %rsp               # sockaddr_in at +40, opt at +56, len at +60
    movq    %rdi, %r12              # ctx_state
    movq    %rsi, %r13              # deadline
    cmpq    $0, _fc_sim_active(%rip)
    je      .L_dt_no_sim
    pushq   %rdx
    pushq   %rcx
    call    _fc_rt_sim_fault_check
    popq    %rcx
    popq    %rdx
    testq   %rax, %rax
    jnz     .L_dt_io
.L_dt_no_sim:
    pushq   %rdx
    pushq   %rcx
    call    .L_wsa_ensure
    movq    %r12, %rdi
    movq    %r13, %rsi
    call    _fc_rt_ctx_err
    popq    %rcx
    popq    %rdx
    testq   %rax, %rax
    jnz     .L_dt_ctx_err

    movq    %rdx, %rdi
    movq    %rcx, %rsi
    call    .L_parse_ipv4_port
    testq   %rcx, %rcx
    jz      .L_dt_io
    movw    $AF_INET, 40(%rsp)
    movw    %dx, 42(%rsp)
    movl    %eax, 44(%rsp)
    movq    $0, 48(%rsp)

    movq    $AF_INET, %rcx
    movq    $SOCK_STREAM, %rdx
    xorq    %r8, %r8
    call    *__imp_socket(%rip)
    cmpq    $INVALID_SOCKET, %rax
    je      .L_dt_io
    movq    %rax, %rbx

    movl    $1, 56(%rsp)
    movq    %rbx, %rcx
    movq    $FIONBIO, %rdx
    leaq    56(%rsp), %r8
    call    *__imp_ioctlsocket(%rip)

    movq    %rbx, %rcx
    leaq    40(%rsp), %rdx
    movq    $16, %r8
    call    *__imp_connect(%rip)
    testl   %eax, %eax
    jz      .L_dt_ok

    call    *__imp_WSAGetLastError(%rip)
    cmpl    $WSAEWOULDBLOCK, %eax
    je      .L_dt_wait
    cmpl    $WSAEINPROGRESS, %eax
    jne     .L_dt_close_io
.L_dt_wait:
    movq    %rbx, %rdi
    movq    $POLLWRNORM, %rsi
    movq    %r12, %rdx
    movq    %r13, %rcx
    call    .L_wsapoll_wait
    testq   %rax, %rax
    jnz     .L_dt_close_err

    movl    $0, 56(%rsp)
    movl    $4, 60(%rsp)
    movq    %rbx, %rcx
    movq    $SOL_SOCKET, %rdx
    movq    $SO_ERROR, %r8
    leaq    56(%rsp), %r9
    leaq    60(%rsp), %rax
    movq    %rax, 32(%rsp)
    call    *__imp_getsockopt(%rip)
    cmpl    $0, 56(%rsp)
    jne     .L_dt_close_io
.L_dt_ok:
    movq    %rbx, %rax
    xorq    %rdx, %rdx
    jmp     .L_dt_ret
.L_dt_close_io:
    movq    $ERR_IO, %rax
.L_dt_close_err:
    pushq   %rax
    movq    %rbx, %rcx
    call    *__imp_closesocket(%rip)
    popq    %rax
.L_dt_ctx_err:
    movq    %rax, %rdx
    movq    $-1, %rax
    jmp     .L_dt_ret
.L_dt_io:
    movq    $-1, %rax
    movq    $ERR_IO, %rdx
.L_dt_ret:
    addq    $88, %rsp
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_net_dial_udp(%rdi = ctx_state, %rsi = deadline, %rdx = addr_ptr, %rcx = addr_len) -> (%rax = sock, %rdx = err)
.global _fc_rt_net_dial_udp
_fc_rt_net_dial_udp:
    pushq   %rbp
    movq    %rsp, %rbp
    pushq   %rbx
    subq    $88, %rsp
    pushq   %rdx
    pushq   %rcx
    call    .L_wsa_ensure
    call    _fc_rt_ctx_err
    popq    %rcx
    popq    %rdx
    testq   %rax, %rax
    jnz     .L_du_ctx_err
    movq    %rdx, %rdi
    movq    %rcx, %rsi
    call    .L_parse_ipv4_port
    testq   %rcx, %rcx
    jz      .L_du_io
    movw    $AF_INET, 40(%rsp)
    movw    %dx, 42(%rsp)
    movl    %eax, 44(%rsp)
    movq    $0, 48(%rsp)
    movq    $AF_INET, %rcx
    movq    $SOCK_DGRAM, %rdx
    xorq    %r8, %r8
    call    *__imp_socket(%rip)
    cmpq    $INVALID_SOCKET, %rax
    je      .L_du_io
    movq    %rax, %rbx
    movl    $1, 56(%rsp)
    movq    %rbx, %rcx
    movq    $FIONBIO, %rdx
    leaq    56(%rsp), %r8
    call    *__imp_ioctlsocket(%rip)
    movq    %rbx, %rcx
    leaq    40(%rsp), %rdx
    movq    $16, %r8
    call    *__imp_connect(%rip)
    testl   %eax, %eax
    jnz     .L_du_close_io
    movq    %rbx, %rax
    xorq    %rdx, %rdx
    jmp     .L_du_ret
.L_du_close_io:
    movq    %rbx, %rcx
    call    *__imp_closesocket(%rip)
.L_du_io:
    movq    $-1, %rax
    movq    $ERR_IO, %rdx
    jmp     .L_du_ret
.L_du_ctx_err:
    movq    %rax, %rdx
    movq    $-1, %rax
.L_du_ret:
    addq    $88, %rsp
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_conn_read(%rdi = sock, %rsi = ctx_state, %rdx = deadline, %rcx = buf, %r8 = len) -> (%rax = n, %rdx = err)
.global _fc_rt_conn_read
_fc_rt_conn_read:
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
    cmpq    $0, _fc_sim_active(%rip)
    je      .L_cr_loop
    call    _fc_rt_sim_fault_check
    testq   %rax, %rax
    jz      .L_cr_loop
    movq    $ERR_IO, %rax
    jmp     .L_cr_err
.L_cr_loop:
    movq    %r12, %rdi
    movq    %r13, %rsi
    call    _fc_rt_ctx_err
    testq   %rax, %rax
    jnz     .L_cr_err
    movq    %rbx, %rcx
    movq    %r14, %rdx
    movq    %r15, %r8
    xorq    %r9, %r9
    call    *__imp_recv(%rip)
    testl   %eax, %eax
    jg      .L_cr_ok
    jz      .L_cr_eof
    call    *__imp_WSAGetLastError(%rip)
    cmpl    $WSAEWOULDBLOCK, %eax
    je      .L_cr_wait
    cmpl    $WSAEINTR, %eax
    je      .L_cr_loop
    movq    $ERR_IO, %rax
    jmp     .L_cr_err
.L_cr_wait:
    movq    %rbx, %rdi
    movq    $POLLRDNORM, %rsi
    movq    %r12, %rdx
    movq    %r13, %rcx
    call    .L_wsapoll_wait
    testq   %rax, %rax
    jz      .L_cr_loop
    jmp     .L_cr_err
.L_cr_ok:
    movl    %eax, %eax
    xorq    %rdx, %rdx
    jmp     .L_cr_ret
.L_cr_eof:
    xorq    %rax, %rax
    movq    $ERR_EOF, %rdx
    jmp     .L_cr_ret
.L_cr_err:
    movq    %rax, %rdx
    xorq    %rax, %rax
.L_cr_ret:
    addq    $40, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

# _fc_rt_conn_write(%rdi = sock, %rsi = ctx_state, %rdx = deadline, %rcx = buf, %r8 = len) -> (%rax = n, %rdx = err)
.global _fc_rt_conn_write
_fc_rt_conn_write:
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
    cmpq    $0, _fc_sim_active(%rip)
    je      .L_cw_loop
    call    _fc_rt_sim_fault_check
    testq   %rax, %rax
    jz      .L_cw_loop
    movq    $ERR_IO, %rax
    jmp     .L_cw_err
.L_cw_loop:
    movq    %r12, %rdi
    movq    %r13, %rsi
    call    _fc_rt_ctx_err
    testq   %rax, %rax
    jnz     .L_cw_err
    movq    %rbx, %rcx
    movq    %r14, %rdx
    movq    %r15, %r8
    xorq    %r9, %r9
    call    *__imp_send(%rip)
    testl   %eax, %eax
    jge     .L_cw_ok
    call    *__imp_WSAGetLastError(%rip)
    cmpl    $WSAEWOULDBLOCK, %eax
    je      .L_cw_wait
    cmpl    $WSAEINTR, %eax
    je      .L_cw_loop
    movq    $ERR_IO, %rax
    jmp     .L_cw_err
.L_cw_wait:
    movq    %rbx, %rdi
    movq    $POLLWRNORM, %rsi
    movq    %r12, %rdx
    movq    %r13, %rcx
    call    .L_wsapoll_wait
    testq   %rax, %rax
    jz      .L_cw_loop
    jmp     .L_cw_err
.L_cw_ok:
    movl    %eax, %eax
    xorq    %rdx, %rdx
    jmp     .L_cw_ret
.L_cw_err:
    movq    %rax, %rdx
    xorq    %rax, %rax
.L_cw_ret:
    addq    $40, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    popq    %rbp
    ret

.global _fc_rt_conn_close_write
_fc_rt_conn_close_write:
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $32, %rsp
    movq    %rdi, %rcx
    movq    $SD_SEND, %rdx
    call    *__imp_shutdown(%rip)
    testl   %eax, %eax
    jz      .L_ccw_ok
    movq    $ERR_IO, %rax
    jmp     .L_ccw_ret
.L_ccw_ok:
    xorq    %rax, %rax
.L_ccw_ret:
    addq    $32, %rsp
    popq    %rbp
    ret

.global _fc_rt_close_fd
_fc_rt_close_fd:
    testq   %rdi, %rdi
    jl      .L_cfd_ok
    pushq   %rbp
    movq    %rsp, %rbp
    subq    $32, %rsp
    movq    %rdi, %rcx
    call    *__imp_closesocket(%rip)
    addq    $32, %rsp
    popq    %rbp
.L_cfd_ok:
    xorq    %rax, %rax
    ret

.section .rodata
.L_localhost: .ascii "localhost"

.section .bss
.balign 8
_fc_wsa_inited: .skip 8
_fc_sig_ctx:    .skip 8
.balign 16
_fc_ctx_pool:   .skip (CTX_POOL_CAP * 16)
