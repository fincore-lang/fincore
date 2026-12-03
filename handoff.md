# FinCore Session Handoff (`handoff.md`)

**Date:** 2026-12-03  
**Base commit / tag:** `v0.29.1` (pushed & tagged; previous ecosystem-wide release `v0.29.0` at `1aaf283`)  
**Working repo:** `/home/rossen/dev/fincore-lang/fincore`

---

## 1. Current Workspace State

All 12 FinCore ecosystem repos are clean and pushed (`v0.29.0` across ecosystem, `v0.29.1` in `fincore` with `examples/headphone_anc/` + `handoff.md`).

**New example in `/home/rossen/dev/fincore-lang/fincore/examples/headphone_anc/`:**
- `examples/headphone_anc/finc.mod` — Linux target (`--deny-warnings -o headphone_anc`, `finc 0.28.0`)
- `examples/headphone_anc/audio_pulse_dual.fc` — pure-FinCore zero-libc Linux PipeWire/PulseAudio Native Protocol v16 client over `AF_UNIX` (`GET_SOURCE_INFO_LIST` / `GET_SINK_INFO_LIST`, `128 KB` discovery buffer, `MaxAudioDevices = 32`, low-latency 8 ms capture / 16 ms playback, non-recursive `paSkipTag`, `StreamFile` for WAV export)
- `examples/headphone_anc/main.fc` — pure-stack Dual-Mic Active Noise Cancellation app for **Laptop Built-in Mic + Logitech G335** (`std/units`, `std/dsp`, `std/optim`, `stop_grad` delay-compensated FxLMS, cross-correlation round-trip latency finder up to 64 ms, Dirac-delta $\hat{S}(z)$ readout, `flow[64]` office burst detector, `--mode=anc`, `--ab`, `--mode=call`, `--list`, `--self-test`)
- `examples/headphone_anc/README.md` — build, usage, and PipeWire setup guide

### Verified Metrics (`examples/headphone_anc`)
- **Offline `--self-test`** (8 ms simulated OS buffer + office fans/AC/footsteps/coworker voices):
  - `[1/3]` Auto-detected RT-latency **`8.000 ms` (`128` samples)**, $\hat{S}(z)$ relative L2 error **`0.0166`** (`< 0.05`)
  - `[2/3]` Dual-Mic FxLMS anti-phase (`40–500 Hz`): **`10.95x`** power reduction (`0` watchdog trips)
  - `[3/3]` Dual-Mic `--mode=call` (voices + footsteps + fans): **`187,865x`** power reduction
  - Speed: `6.3 s` audio in **`~85 ms`** (>70× faster than real time)
- **Static Memory Certificate (`../../bin/finc mem .`)**:
  - `Static .bss/.data: 0 bytes`, `Mem slabs: 0 bytes`
  - `Total Worst-Case RAM: 212,334 bytes (EXACT STATIC BOUND)`
  - `ldd ./headphone_anc` → `not a dynamic executable`
- **Live Hardware Verification (User's Machine)**:
  - Hardware: Intel Raptor Lake cAVS (`alsa_card.pci-0000_00_1f.3-platform-skl_hda_dsp_generic`) + **Logitech G335** (3.5 mm TRRS)
  - Dual-mic unlock on PipeWire:
    ```bash
    pactl set-card-profile alsa_card.pci-0000_00_1f.3-platform-skl_hda_dsp_generic pro-audio
    pw-metadata -n settings 0 clock.force-quantum 128
    ```
    *(Reset back later with `pactl set-card-profile alsa_card.pci-0000_00_1f.3-platform-skl_hda_dsp_generic HiFi` and `pw-metadata -n settings 0 clock.force-quantum 0`.)*
  - Auto-detected nodes in `pro-audio`:
    - `[REF MIC]`: `pro-input-6` (Laptop built-in SOF DMIC 48 kHz; `pro-input-7` is 16 kHz)
    - `[G335MIC]`: `pro-input-0` (Logitech G335 boom mic)
    - `[G335OUT]`: `pro-output-0` (Logitech G335 40 mm headphones)
  - Live calibration succeeded cleanly:
    `Measured G335 RT-latency: 42.500000 ms (680 samples) | S_hat: [-0.052484, -0.032779, 0.284916, 0.200230]`
  - Recent fixes already compiled into `./headphone_anc`:
    - `--mask=0` by default (zero white noise; optional 2nd-order `< 450 Hz` brownian mask via `--mask=0.006`)
    - Quiet broadband calibration probe (`0.008` = `-42 dBFS`) + unit-norm `S_hat`
    - Band-passed `40–500 Hz` `Ref` VU meter (removes DMIC DC offset)
    - `--ab` live toggle (`6 s [ANC ON ]` ↔ `3 s [ANC OFF]` with `Err=... dB`)
    - Worked around `formatTo` compiler crash by writing `barRef[:]`/`barErr[:]`/`barOut[:]` directly via `io.WriteStdout`.

---

## 2. Where to Continue Next Session

### Priority 1: Live Test & Polish `examples/headphone_anc`
1. User hasn't yet run the freshly fixed `./headphone_anc --ab` and `./headphone_anc --mode=call --seconds=10` after the `formatTo` crash workaround.
2. Check user's ear feedback on:
   - `./headphone_anc --ab` (near a fan/hum or constant `< 300 Hz` tone)
   - `./headphone_anc --mode=call --seconds=10` (`office_raw.wav` vs `office_clean.wav` A/B comparison)
   - Optional: try `--ref=pro-input-7` (native 16 kHz DMIC) to see if PipeWire latency drops further below `42.5 ms`.
3. Before committing `examples/headphone_anc`:
   - Delete temporary compiled binary `examples/headphone_anc/headphone_anc` and any `office_*.wav`.
   - Run `make test-examples` and verify `git status`.

### Priority 2: Fix 3 Real Compiler Bugs Discovered in This Session (for `v0.29.1` / `v0.30.0`)

#### Bug A — `formatTo` corrupts floats / segfaults when mixing `%f` and `%s` (`string(byteSlice)`)
- **Minimal Repro 1 (wrong value — prints `0.000000` instead of `32.500000`):**
  ```fc
  package main with Stdio
  func main(io Stdio) i32 {
      var msg [384]byte
      var barOut [12]byte
      for i := usize(0); i < 12; i++ { barOut[i] = '#' }
      p := formatTo(msg[:], " (%f dB) Anti[%s]\n", 32.5, string(barOut[:]))
      _ = io.WriteStdout(msg[:p])
      return 0
  }
  ```
- **Minimal Repro 2 (SIGSEGV, exit 139):**
  ```fc
  p := formatTo(msg[:], "  [%s] Ref[%s] Err[%s] (%f dB) Anti[%s] DSP=%f us\n",
      stTag, string(barRef[:]), string(barErr[:]), errDb, string(barOut[:]), avgUs)
  ```
- **Where to look:** `compiler/codegen/codegen_call.fc` (`emitFormatToCall`, line ~1398+) and `compiler/mir/lower.fc` / `compiler/codegen/x64_mir.fc` (how `formatTo` arguments and `string([]byte)` temporaries are evaluated/passed when floats and strings are interleaved).
- **Action:** Fix root cause and add regression tests covering mixed `%s` / `%f` / `string([]byte)` in `tests/`.

#### Bug B — `finc build -g` (DWARF v4 + `.symtab`) unsupported in MIR x86-64 backend
- **Symptom:** Running `finc build -g .` on any package using `flow` (e.g. `examples/headphone_anc`, `examples/voice_denoise`) currently falls back to the legacy AST x86-64 backend and fails with:
  `error[E6001]: unsupported construct 'AST node' (kind=91/92) on target 'x86_64'`.
  Meanwhile normal MIR builds omit `.symtab` / DWARF v4, so `gdb` / `coredumpctl debug` show `?? ()` with no function names or line numbers.
- **Where to look:** `compiler/main.fc` (where `-g` disables MIR), `compiler/codegen/x64_mir.fc`, and `compiler/codegen/elf.fc` (reuse/port existing DWARF v4 line/subprogram + `.symtab` emission, and optionally emit `.note.gnu.build-id`).
- **Action:** Wire `-g` (DWARF v4 + `.symtab`) directly into the MIR x86-64 backend so `gdb` and `coredumpctl debug` show full backtraces & source lines for all FinCore programs including `flow`.

#### Bug C — Slicing a pointer-to-array (`(*[N]T)[:]`) in MIR
- **Symptom:** Given `sHat *[8]f64`, writing `sHat[:]` lowered in MIR to:
  ```
  %56 = slice_len %2
  %57 = index_addr[slice] %2[%55] * 8 [bounds_proven]
  ```
  treating the 8-byte `*[8]f64` pointer as a 24-byte slice header (producing garbage/0 length instead of ptr=`%2`, len=`8`).
- **Where to look:** `compiler/mir/lower.fc` (slice expression lowering when base type is `TKindPtr` pointing to `TKindArray`).
- **Action:** Fix `(*[N]T)[lo:hi]` lowering in MIR (`ptr = base + lo*elemSz`, `len = hi - lo`, defaulting `hi = N`) and add a unit test.

---

## 3. Useful Reference Paths & Commands

- Guide artifact from previous session: `/home/rossen/.gemini/antigravity/brain/e624942a-bcc1-4701-b3b3-44952b7c1585/flow_anc_guide.md`
- Standard full verification suite (from `/home/rossen/dev/fincore-lang/fincore`):
  ```bash
  make finc-seed bootstrap test-compiler test-std test-examples lint
  ```
- Compiler build & example build:
  ```bash
  cd /home/rossen/dev/fincore-lang/fincore/examples/headphone_anc
  ../../bin/finc build @linux && ./headphone_anc --self-test && ../../bin/finc mem .
  ```
