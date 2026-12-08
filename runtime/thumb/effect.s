# runtime/thumb/effect.s — One-Shot Delimited Continuations for ARMv6-M (RP2040 / Cortex-M0+)
#
# Symmetric with runtime/linux_amd64/effect.s, runtime/windows_amd64/effect.s,
# and runtime/avr/effect.s. Assembled in-memory by compiler/codegen/thumb_asm.fc
# (zero arm-none-eabi-as / arm-none-eabi-gcc!).
#
# 36-byte ThumbCont descriptor layout (4-byte aligned, zero heap, static SRAM / stack):
#   +0:  parentSP  (u32)
#   +4:  childSP   (u32)
#   +8:  state     (u32: 0=running, 1=suspended, 2=done)
#   +12: op        (u32: 0=normal return, 1..255=yielded op)
#   +16: arg0      (u32: fiber waitPtr / effect op argPtr)
#   +20: arg1      (u32: fiber sleepUs / effect op argVal)
#   +24: resumeVal (u32: value passed back by resume(v) -> returned by contYield)
#   +28: prevCont  (u32: saved outer _fc_th_cur_cont for nested handle/fiber)
#   +32: retPtr    (u32: effect op return-value slot pointer)

.text

# _fc_rt_cont_start_on(r0=cont, r1=stackTop, r2=fnAddr, r3=envPtr) -> r0=op
.global _fc_rt_cont_start_on
_fc_rt_cont_start_on:
    push {r4, r5, r6, r7, lr}
    mov  r4, sp
    str  r4, [r0, #0]
    movs r4, #0
    str  r4, [r0, #8]
    str  r4, [r0, #12]
    ldr  r5, =_fc_th_cur_cont
    ldr  r4, [r5, #0]
    str  r4, [r0, #28]
    str  r0, [r5, #0]
    mov  sp, r1
    mov  r6, r3
    blx  r2

    # Child returned normally: mark state=2 (done), op=0, restore prevCont & parentSP.
    ldr  r5, =_fc_th_cur_cont
    ldr  r0, [r5, #0]
    movs r4, #2
    str  r4, [r0, #8]
    movs r4, #0
    str  r4, [r0, #12]
    ldr  r4, [r0, #28]
    str  r4, [r5, #0]
    ldr  r4, [r0, #0]
    mov  sp, r4
    movs r0, #0
    pop  {r4, r5, r6, r7, pc}

# _fc_rt_cont_yield(r0=contOr0, r1=op, r2=arg0, r3=arg1) -> r0=resumeVal
.global _fc_rt_cont_yield
_fc_rt_cont_yield:
    cmp  r0, #0
    bne  .L_cy_have
    ldr  r0, =_fc_th_cur_cont
    ldr  r0, [r0, #0]
    cmp  r0, #0
    beq  .L_cy_ret0
.L_cy_have:
    push {r4, r5, r6, r7, lr}
    mov  r4, sp
    str  r4, [r0, #4]
    movs r4, #1
    str  r4, [r0, #8]
    str  r1, [r0, #12]
    str  r2, [r0, #16]
    str  r3, [r0, #20]
    ldr  r5, =_fc_th_cur_cont
    ldr  r4, [r0, #28]
    str  r4, [r5, #0]
    ldr  r4, [r0, #0]
    mov  sp, r4
    mov  r0, r1
    pop  {r4, r5, r6, r7, pc}
.L_cy_ret0:
    movs r0, #0
    bx   lr

# _fc_rt_cont_resume(r0=cont) -> r0=op
.global _fc_rt_cont_resume
_fc_rt_cont_resume:
    ldr  r1, [r0, #8]
    cmp  r1, #1
    bne  .L_cr_ret0
    push {r4, r5, r6, r7, lr}
    mov  r4, sp
    str  r4, [r0, #0]
    movs r4, #0
    str  r4, [r0, #8]
    ldr  r5, =_fc_th_cur_cont
    ldr  r4, [r5, #0]
    str  r4, [r0, #28]
    str  r0, [r5, #0]
    ldr  r4, [r0, #4]
    mov  sp, r4
    ldr  r0, [r0, #24]
    pop  {r4, r5, r6, r7, pc}
.L_cr_ret0:
    movs r0, #0
    bx   lr

# _fc_rt_cont_resume_val(r0=cont, r1=val) -> r0=op
.global _fc_rt_cont_resume_val
_fc_rt_cont_resume_val:
    str  r1, [r0, #24]
    b    _fc_rt_cont_resume

# _fc_rt_cont_abort(r0=cont)
.global _fc_rt_cont_abort
_fc_rt_cont_abort:
    movs r1, #2
    str  r1, [r0, #8]
    bx   lr
