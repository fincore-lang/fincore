# runtime/avr/effect.s — One-Shot Delimited Continuations for 8-bit AVR (ATmega32U4)
#
# Symmetric with runtime/linux_amd64/effect.s and runtime/windows_amd64/effect.s.
# Assembled in-memory by compiler/codegen/avr_asm.fc (zero avr-as / avr-gcc!).
#
# 20-byte AvrCont descriptor layout (zero heap, static SRAM / stack):
#   +0..+1:   parentSP   (u16)
#   +2..+3:   childSP    (u16)
#   +4:       state      (u8: 0=running, 1=suspended, 2=done)
#   +5:       op         (u8: 0=normal return, 1..255=yielded op)
#   +6..+7:   arg0       (u16: fiber waitPtr / effect op argPtr)
#   +8..+11:  arg1       (u32: fiber sleepMs / effect op argVal)
#   +12..+15: resumeVal  (u32: value passed back by resume(v) -> returned by contYield)
#   +16..+17: prevCont   (u16: saved outer _fc_avr_cur_cont for nested handle/fiber)
#   +18..+19: extra      (u16: reserved)

.equ SPL, 0x3D
.equ SPH, 0x3E

.text

# _fc_rt_cont_start_on(r16:r17=cont, r18:r19=stackTop, r22:r23=fnWordAddr, r24:r25=envPtr)
#   -> r22..r25 = op (0 = child returned normally, >0 = yielded op)
.global _fc_rt_cont_start_on
_fc_rt_cont_start_on:
    push r2
    push r3
    push r4
    push r5
    push r6
    push r7
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    push r14
    push r15
    push r16
    push r17
    push r28
    push r29

    movw r30, r16
    in   r20, SPL
    in   r21, SPH
    std  Z+0, r20
    std  Z+1, r21
    std  Z+4, r1
    std  Z+5, r1

    cli
    lds  r20, _fc_avr_cur_cont
    lds  r21, _fc_avr_cur_cont+1
    std  Z+16, r20
    std  Z+17, r21
    sts  _fc_avr_cur_cont, r16
    sts  _fc_avr_cur_cont+1, r17
    out  SPH, r19
    out  SPL, r18
    sei

    movw r30, r22
    movw r12, r24
    icall

    # Child returned normally: mark state=2 (done), op=0, restore prevCont & parent SP.
    lds  r30, _fc_avr_cur_cont
    lds  r31, _fc_avr_cur_cont+1
    ldi  r16, 2
    std  Z+4, r16
    std  Z+5, r1
    ldd  r18, Z+0
    ldd  r19, Z+1
    ldd  r20, Z+16
    ldd  r21, Z+17

    cli
    sts  _fc_avr_cur_cont, r20
    sts  _fc_avr_cur_cont+1, r21
    out  SPH, r19
    out  SPL, r18
    sei

    pop  r29
    pop  r28
    pop  r17
    pop  r16
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  r11
    pop  r10
    pop  r9
    pop  r8
    pop  r7
    pop  r6
    pop  r5
    pop  r4
    pop  r3
    pop  r2
    clr  r22
    clr  r23
    clr  r24
    clr  r25
    ret

# _fc_rt_cont_yield(r16:r17=cont_or_0, r18=op, r20:r21=arg0, r22..r25=arg1)
#   -> r22..r25 = resumeVal (when resumed via _fc_rt_cont_resume / _fc_rt_cont_resume_val)
.global _fc_rt_cont_yield
_fc_rt_cont_yield:
    mov  r19, r16
    or   r19, r17
    brne .L_cy_have_cont
    lds  r16, _fc_avr_cur_cont
    lds  r17, _fc_avr_cur_cont+1
    mov  r19, r16
    or   r19, r17
    brne .L_cy_have_cont
    clr  r22
    clr  r23
    clr  r24
    clr  r25
    ret

.L_cy_have_cont:
    movw r30, r16
    ldi  r19, 1
    std  Z+4, r19
    std  Z+5, r18
    std  Z+6, r20
    std  Z+7, r21
    std  Z+8, r22
    std  Z+9, r23
    std  Z+10, r24
    std  Z+11, r25

    push r2
    push r3
    push r4
    push r5
    push r6
    push r7
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    push r14
    push r15
    push r16
    push r17
    push r28
    push r29

    in   r20, SPL
    in   r21, SPH
    std  Z+2, r20
    std  Z+3, r21
    ldd  r20, Z+0
    ldd  r21, Z+1
    ldd  r22, Z+16
    ldd  r23, Z+17

    cli
    sts  _fc_avr_cur_cont, r22
    sts  _fc_avr_cur_cont+1, r23
    out  SPH, r21
    out  SPL, r20
    sei

    pop  r29
    pop  r28
    pop  r17
    pop  r16
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  r11
    pop  r10
    pop  r9
    pop  r8
    pop  r7
    pop  r6
    pop  r5
    pop  r4
    pop  r3
    pop  r2
    mov  r22, r18
    clr  r23
    clr  r24
    clr  r25
    ret

# _fc_rt_cont_resume(r16:r17=cont) -> r22..r25 = next op (0 = done)
# Resumes with resumeVal = 0 (used by std/fiber).
.global _fc_rt_cont_resume
_fc_rt_cont_resume:
    clr  r22
    clr  r23
    clr  r24
    clr  r25
    rjmp _fc_rt_cont_resume_val

# _fc_rt_cont_resume_val(r16:r17=cont, r22..r25=resumeVal) -> r22..r25 = next op (0 = done)
# Resumes a suspended continuation and delivers resumeVal to the child's contYield return.
.global _fc_rt_cont_resume_val
_fc_rt_cont_resume_val:
    movw r30, r16
    ldd  r18, Z+4
    cpi  r18, 1
    breq .L_cr_ok
    clr  r22
    clr  r23
    clr  r24
    clr  r25
    ret

.L_cr_ok:
    std  Z+12, r22
    std  Z+13, r23
    std  Z+14, r24
    std  Z+15, r25

    push r2
    push r3
    push r4
    push r5
    push r6
    push r7
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    push r14
    push r15
    push r16
    push r17
    push r28
    push r29

    in   r20, SPL
    in   r21, SPH
    std  Z+0, r20
    std  Z+1, r21
    std  Z+4, r1
    ldd  r20, Z+2
    ldd  r21, Z+3

    cli
    lds  r22, _fc_avr_cur_cont
    lds  r23, _fc_avr_cur_cont+1
    std  Z+16, r22
    std  Z+17, r23
    sts  _fc_avr_cur_cont, r16
    sts  _fc_avr_cur_cont+1, r17
    out  SPH, r21
    out  SPL, r20
    sei

    pop  r29
    pop  r28
    pop  r17
    pop  r16
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  r11
    pop  r10
    pop  r9
    pop  r8
    pop  r7
    pop  r6
    pop  r5
    pop  r4
    pop  r3
    pop  r2

    # Deliver resumeVal from active AvrCont into r22..r25 before returning to child.
    lds  r30, _fc_avr_cur_cont
    lds  r31, _fc_avr_cur_cont+1
    ldd  r22, Z+12
    ldd  r23, Z+13
    ldd  r24, Z+14
    ldd  r25, Z+15
    ret

# _fc_rt_cont_abort(r16:r17=cont) — marks continuation done (state=2).
.global _fc_rt_cont_abort
_fc_rt_cont_abort:
    movw r30, r16
    ldi  r18, 2
    std  Z+4, r18
    ret
