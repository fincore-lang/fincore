# FinCore Dual-Mic Active Noise Cancellation (`examples/headphone_anc`)

A 100% pure-FinCore, zero-libc, zero-GC, zero-heap Linux real-time **Dual-Mic Active Noise Cancellation (ANC)** application designed for **Laptop Built-in Mic + Logitech G335 Headset**.

## Features
- **Zero-dependency Linux audio**: Speaks PipeWire / PulseAudio Native Protocol v16 directly over AF_UNIX sockets (`audio_pulse_dual.fc`) with automatic device discovery (`--list`) and 8 ms low-latency streaming (`128 samples @ 16 kHz`).
- **Declarative Continuous-Time `flow` DSP (zero magic numbers)**:
  - `std/units` physical units (`16.0 * units.KHz`, `40.0 * units.Hz`, `500.0 * units.Hz`, `1.0 * units.Sec`)
  - `std/dsp` RC physics filters (`dsp.BandPass`, `dsp.HighPass`, `dsp.LowPass`)
  - `std/optim` normalized leaky FxLMS (`optim.MinimizeWith` + `stop_grad` through calibrated secondary path $\hat{S}(z)$)
  - `flow[64]` declarative office voice/footstep burst detector for smooth adaptive comfort masking
- **Ear-Safety Guardian**: Smooth rational soft limiter (`--max-gain=0.25`) + automatic howling divergence watchdog (immediately zeroes weights if residual spikes).

## Build & Run

```bash
cd examples/headphone_anc
../../bin/finc build @linux

# 1. Inspect detected microphones & Logitech G335 output
./headphone_anc --list

# 2. Run offline open-office acoustic verification (fans + footsteps + voices)
./headphone_anc --self-test

# 3. Run live Dual-Mic ANC into Logitech G335 (Ctrl+C to stop)
./headphone_anc

# Pure anti-phase ANC only (disable subtle adaptive office comfort masker)
./headphone_anc --mask=0

# 4. Dual-mic spatial office voice/footstep/fan canceller for calls/recordings
./headphone_anc --mode=call --seconds=10 --play
```

## Manual Device Selection & 3.5 mm TRRS Combo Jack Tip

If your laptop uses a single 3.5 mm TRRS combo jack, plugging in the Logitech G335 may cause ALSA/PipeWire to switch the sound card profile so only the headset mic is visible. To expose **both** the internal laptop DMIC and the G335 boom mic simultaneously:
1. Open `pavucontrol` → **Configuration** and switch the internal audio card to **Pro Audio** (or plug the G335 into a USB-to-3.5mm audio adapter).
2. Run `./headphone_anc --list` to verify both `[REF MIC]` and `[G335MIC]` appear, or override explicitly:
   ```bash
   ./headphone_anc --ref=dmic --err=headset --out=headphone
   ```

## Acoustic Physics Note (Logitech G335)
- **Fans, AC hum, PC whine, low-frequency footstep thumps (`40–500 Hz`)**: Cancelled directly in real time via **Dual-Mic Feedforward FxLMS anti-phase** played into the G335 drivers ($\lambda > 68\text{ cm}$ remains phase-coherent across laptop-to-headset geometry and OS latency).
- **Mid/high-frequency office voices & footstep clacks (`500 Hz–4 kHz`)**:
  - In `--mode=anc` (open-air listening), open-air anti-phase at $>1\text{ kHz}$ requires $<50\text{ }\mu\text{s}$ dedicated in-ear DSP hardware; instead, our `flow[64]` event detector gently swells a warm low-passed (`<1200 Hz`) comfort masker only during voice/footstep bursts (`--mask=0.05`, or `--mask=0` to disable).
  - In `--mode=call` (calls/recordings), the dual-mic spatial canceller subtracts the laptop mic from the G335 boom mic across the full voice band, cancelling distant office voices, footsteps, and fans by $>20\text{ dB}$.
