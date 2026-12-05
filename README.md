# FinCore

**FinCore** (`v0.16.0`) is a finitist systems programming language with **Go ergonomics** that compiles directly to **standalone native machine code** with **zero external toolchain** — **no `libc`, no garbage collector, no runtime VM, no `gcc`/`clang`/`lld`**.

Read the full language manifesto, mathematical foundations, and roadmap in [`VISION.md`](VISION.md).

## Core Principles

| Classical limit | FinCore rule |
| :--- | :--- |
| Girard–Hurkens paradox (`Type : Type`) | Strict split between **provably terminating Layer-2 total functions** (`func`), **fuel-bounded `comptime`**, and orthogonal **`with Div`** (potential non-termination) / **`with Unsafe`** (raw memory/FFI) / **`with Globals`** (mutable global state) effects. |
| Cantor-style diagonalization | **Stratified intensional type codes** (`Code n` / `El`) and **statically bounded capacities** (`E3014` on `NewArena`, `NewScope`, `NewFiberScope`, `NewParScope`). |
| Parametricity vs. ambient authority | **Zero ambient authority** via scoped OS capability values (`Syscall`, `FS`, `Net`, `Exec`, `Stdio`, `Clock`, `Env`, `Signals`), user-defined `scoped type`, **package-level capability ceilings** (`package foo pure` / `package foo with ...`, `E5004`), and **linear resources** closed exactly once (`E3003`–`E3005`). |

## Highlights (`v0.16.0`)

- **Self-Contained Single Binary, `pure` Core & Unified Typed MIR (`v0.16.0`):**
  - **100% self-contained `finc` binary (~4.3 MiB):** All 10 `runtime/{linux,windows}_amd64/*.s` files and all 44 `std/*` packages are embedded in `.rodata` via `package bundle pure` (`FINCROOT`/`FINCORE_ROOT` retired; optional `FINC_DEV_ROOT` dev override).
  - **7 sealed `pure` compiler packages (`E5004`):** `version`, `bundle`, `pool`, `syntax`, `types`, `analysis`, `mir` (plus `Globals`-free `cli`, `cmd/init`, `cmd/fmt`, `cmd/parse`).
  - **Unified Typed Structured MIR (`compiler/mir`):** Lowers `match`, `defer`, `?`, `select`, `handle`/`resume`, zero-init, constant folding, dead-branch elimination, and liveness-based stack-slot reuse ONCE across all 6 backends (`x86_64`, `wasm32`, `thumb`, `avr`, `wgsl`, `spirv`) with pure `EvalVM` and cross-target differential tests.

- **Game Engine, GPU & Reflection Upgrades (`v0.15.0`–`v0.15.1`):**
  - **Universal `embed`/`embedBytes`** across native ELF64/PE32+ and Wasm32, comptime/Wasm struct reflection (`std/core` meta + Go-style struct tags), and float `where` refinement proofs.
  - **SPIR-V 1.3 & WGSL GPU Shaders:** Fragment `PushConstants`, `gpu.Exp`, raymarching loop-merge (`OpLoopMerge`), and 3D PBR demo (`examples/games/solaris`) alongside `alchemy_sand`, `neon_racer`, and `swarm_arena`.
  - **Pure zero-GC game & media stdlib:** `std/audio` (deterministic stereo PCM mixer & synth), `std/assets` (QOI image decoder & atlas packer), and `std/ecs` (cache-friendly sparse-set ECS with time-travel snapshots).
- **Explicit `Globals` Ceiling & Unified Cross-Target Core (`v0.14.0`):**
  - **`Globals` effect in `E5004` / `E5005`:** All 44 `std/*` packages are sealed with strict package ceilings (zero ambient globals); unused `with` entries are rejected.
  - **Unified language core across targets:** `match`, `defer`, `?`, and `select` lowered uniformly across x86-64, Wasm32, ARM Thumb-2 (RP2040), and AVR with `E6001` no-silent-drop guards, in-process AVR VM, and cross-target differential tests.
  - **Layer-2 monotonic loop prover (`T3`)**, `finc <version>` directive in `finc.mod`, and `--define`/`-D` compile-time const overrides.
- **CSP Concurrency + Discrete Synchronous Dataflow (`v0.13.0`):**
  - **Go-style `select` statement** (`case v, ok := <-ch:`, `case ch <- val:`, `case err := ch <- val:`, `case cancelled:`, `default:`) with lock-free round-robin fairness (`_fc_rt_select_rr`), structural `TryRecv`/`TrySend` duck-typing, zero-alloc stack `chan.After` / `chan.NewTicker`, and Layer-2 Total non-blocking `select` (`default:`).
  - **Dataflow pipe operator `|>`** (`x |> f |> g(a)`) and **ADT `match` guards** (`Pat if cond -> ...`) with sound exhaustiveness (`E2012`).
  - **Pure standard libraries:** `std/flow` (Lustre-inspired `Pre`, `RisingEdge`, `FallingEdge`, `WindowSum`, `Debounce`, `Hysteresis`), `std/datalog` (DBSP Z-Set incremental streaming Datalog), `std/durable` (`O_APPEND` + `fdatasync(2)` WAL + idempotency keys), `std/crypto/tls` (pure-FinCore RFC 8446 TLS 1.3 + ChaCha20-Poly1305/AES-GCM/X25519), and comptime struct codecs (`std/flag`, `std/json`, `std/sql`, `std/http`).

- **Zero External Toolchain (8 Targets Built-In):**
  - **Linux x86-64 ELF64** (static & zero-gcc dynamic linker + native DWARF v4 `-g` debug info)
  - **Windows x86-64 PE32+** (cross-compiled `.exe` directly from Linux, zero MinGW/MSVC, with 4 KiB guard-page stack probing)
  - **RP2040 / ARM Cortex-M0+ Thumb-2** (native `.uf2` images + WCSE 264 KiB SRAM budget verifier; board drivers in [`fincore-lang/rp2040`](https://github.com/fincore-lang/rp2040))
  - **AVR / ATmega32U4** (native Intel `.hex` codegen + in-process AVR VM; board drivers in [`fincore-lang/avr`](https://github.com/fincore-lang/avr), standalone uploader in [`fincore-lang/flash`](https://github.com/fincore-lang/flash))
  - **WebAssembly 1.0 + WASI** (`.wasm`)
  - **GPU Shaders & WebGPU** (`--target=spirv` SPIR-V 1.3, `--target=wgsl`, `--target=web` self-contained WebGPU+WASM HTML5 bundle)
  - **Live Native CPU + GPU Hot-Reload** (`--hot-reload`, `--hot-patch`, `finc watch --live`)
- **98.7% Layer-2 Total, 100% Self-Contained Compiler & Unified Typed MIR:**
  - Single-binary `finc` (~4.3 MiB, zero `FINCROOT`/`FINCORE_ROOT` needed): embeds all `runtime/{linux,windows}_amd64/*.s` and all 44 `std/*` packages directly in `.rodata` via `package bundle pure` (optional `FINC_DEV_ROOT` dev override).
  - `compiler/` (~69.6k LOC across **25 acyclic packages**) self-compiles to a **bit-for-bit 3-stage fixed point** (`stage2.s == stage3.s`, `finc2 == finc3`).
  - `1,451 / 1,470` functions+methods are provably terminating Layer-2 total (`6,168` call edges, `2,706` bounds checks statically proven, only `19` `Div` functions).
  - **7 sealed `pure` core packages** (`version`, `bundle`, `pool`, `syntax`, `types`, `analysis`, `mir`) with zero `Globals` (`E5004`), plus `Globals`-free `cli`, `cmd/init`, `cmd/fmt`, and `cmd/parse`.
  - **Unified Typed Structured MIR (`compiler/mir`, `package mir pure`):** Lowers `match` (stmt/expr/OR/guards/enum payloads), `defer` (LIFO + eager args), `?` (`error`/`Option`/`Result` + defer unwind), `select`, `handle`/`resume`, zero-init, constant folding, dead-branch elimination, and liveness-based lexical stack-slot reuse ONCE across all 6 backends (`x86_64`, `wasm32`, `thumb`, `avr`, `wgsl`, `spirv`), verified by a pure Layer-2 Total MIR reference interpreter (`mir.EvalVM`) and cross-target differential tests.
  - Strict acyclic package DAG with `E5004` ceilings (`0` cross-package cycles, `Exec` isolated strictly to `cmd/run`, `cmd/test`, and `cmd/get`).
- **Compile-Time Soundness & Architecture Invariants:**
  - `E2006`: package import cycles forbidden.
  - `E2016` / `E2017`: unused private top-level functions and Go-style cross-package unexported symbol/field/method/type access forbidden.
  - `E3010`–`E3014`: static data-race detection, `Unsafe` boundary enforcement, deterministic `ParScope` checks, $O(V+E)$ Kosaraju SCC WCSE stack proofs (exact on DAGs + bounded recursion via constant `decreases(K - v)`), and bounded arena/scope capacities.
  - `E4002` / `E4004`: $O(V+E)$ Kosaraju SCC totality prover (T1–T3) + integer type-checked `decreases(expr)`.
  - `E5001` / `E5004` / `E5005`: orthogonal `Div` vs `Unsafe` vs `Globals` enforcement (plain `extern func` defaults to Layer-2 Total + `Unsafe`, `extern driver func` / `with Div` opt-in), package capability ceilings (`package ... pure` / `with ...`), and rejection of unnecessary `with Div`, unused OS capability parameters, or unused entries in `package ... with ...`.
  - `E6001`: strict backend guard rejecting any unsupported AST/MIR construct rather than silently dropping it.
- **Language Features:** Algebraic effects (`effect`/`with`/`handle`) & one-shot linear continuations (`resume`), indexed dependent array types (`[m + n]T`) with `where` refinement proofs & bounds-check elimination, immutable views (`const []T`, `const *T`, zero-alloc `string` ↔ `const []byte`), compile-time embedding (`embed`/`embedBytes`), bounded scoped `Arena`, M:N `epoll` Fiber Scheduler (`NewFiberScope`), deterministic parallel workers (`NewParScope`), lock-free `Atomic[T]`, shallow generic constraints (`Equal`/`Ordered`/`Numeric`), typestates & session protocols, and `finc.mod` + SHA-256 `finc.lock` modules.
- **FinCore Living Studio (`finc studio`):** Built-in zero-dependency interactive compiler inspector with 5 lenses, including **Relational Insights (Datalog)** (`dead(F)`, `file_cycle(A,B)`, `div_root(F)`, `reaches_cap(F,"Exec")`, `hub(F,N)`, `pure_candidate(File)`), shortest capability witness paths, and package DAG explorer.
- **Deterministic Chaos Simulation (`finc test --sim`):** Seed-reproducible virtual-clock/fault-injection testing (`std/sim`).

## Self-Hosting Bootstrap & Modular Compiler Architecture

`bootstrap/seed/finc_seed.s.gz` is a rolling native assembly seed (zero Go required for self-hosting). `bootstrap/cmd/finc0` (Go) is permanently frozen at v0.1 Native.

```text
bootstrap/seed/finc_seed.s.gz ──► finc_seed ──► finc1 ──► finc2 == finc3 (bit-for-bit fixed point)
```

`compiler/` is a clean, strictly acyclic 25-package module (`module finc`):

```text
compiler/
├── finc.mod                  # module finc
├── main.fc                   # thin CLI dispatcher (package main)
├── version/                  # package version pure          (build version string via --define)
├── bundle/                   # package bundle pure           (embedded runtime/*.s + std/* archives in .rodata)
├── pool/                     # package pool pure             (arenas, string interner, diags, overlays, float)
├── syntax/                   # package syntax pure           (lexer, ast, parser, parallel lexer)
├── types/                    # package types pure            (type system, layout, effects, capabilities)
├── analysis/                 # package analysis pure         (semantic graph collector, WCSE memory analyzer)
├── mir/                      # package mir pure              (unified typed MIR, lowering, opt/verify, EvalVM)
├── store/                    # package store with Globals    (.bss arena backing for upper compiler stages)
├── sema/                     # package sema with FS, Env, Globals (resolve, comptime, prove, check, mod, define, embed)
├── codegen/                  # package codegen with Globals  (MIR->x64/Wasm32/Thumb-2/AVR/WGSL/SPIR-V, ELF64, PE32+, web, hot)
├── cli/                      # package cli with Stdio        (text & JSON diagnostic formatting, CLI flags; 0 Globals)
└── cmd/                      # CLI subcommands with minimal per-package capability ceilings:
    ├── init/ fmt/ parse/     #   FS, Env, Stdio (0 Div, 0 Exec, 0 Globals)
    ├── check/ graph/ mem/    #   FS, Env, Stdio, Globals (0 Div, 0 Exec)
    ├── build/                #   FS, Env, Stdio, Div, Globals (0 Exec)
    ├── studio/               #   Net, Clock, Signals, FS, Env, Stdio, Div, Context, Conn, Globals (0 Exec)
    ├── lsp/                  #   Stdio, Env, FS, Div, Globals (0 Exec)
    ├── watch/                #   FS, Clock, Env, Stdio, Div, Globals (0 Exec)
    └── run/ test/ get/       #   only subcommands holding Exec
```

## Example

```go
// Layer 2: the compiler proves this terminates (slice-shrink rule T2)
func writeAll(ctx Context, conn Conn, data []byte) error {
	for rem := data; len(rem) > 0; {
		n, err := conn.Write(ctx, rem)
		if err != nil {
			return err
		}
		if n == 0 {
			return ErrZeroWrite
		}
		rem = rem[n:]
	}
	return nil
}
```

See [`examples/tcp_echo.fc`](examples/tcp_echo.fc), [`examples/universal_gpu/`](examples/universal_gpu/), [`examples/games/`](examples/games/), [`examples/living_studio/`](examples/living_studio/), and [`docs/guide.md`](docs/guide.md).

## Repository Layout

```text
VISION.md              Language manifesto, type-theoretic foundations, and roadmap
compiler/              Self-hosted native compiler in 100% FinCore (25 acyclic packages, 7 pure core packages + unified MIR + embedded bundle, v0.16.0)
bootstrap/             Rolling native seed (bootstrap/seed/) + frozen Stage-0 Go bootstrap (finc0)
runtime/linux_amd64/   Pure x86_64 Linux syscall runtime (sys, fmt, net, scope, fiber, effect — zero libc/GC)
runtime/windows_amd64/ Pure x86_64 Win64 PE32+ runtime (kernel32/ws2_32 — zero MinGW/MSVC)
std/                   44 zero-GC stdlib packages (assets, audio, chan, crypto/{aesgcm,chacha20poly1305,hkdf,sha256,tls,x25519}, datalog, durable, ecs, flag, flow, gpu, hot, http, json, lens, net, os, sim, sql, ...)
examples/              Native ELF64, Win64, WebGPU, Wasm32, RP2040, AVR, hot-reload, games (SOLARIS/Neon Racer/Swarm Arena/Alchemy Sand), and Living Studio demos
testdata/              Conformance & integration suite (pass/, fail/, v07/, integration/)
docs/                  Language guide, design decisions, stdlib & runtime references
```

## Ecosystem Repositories (`github.com/fincore-lang`)

- Hardware & Embedded: [`avr`](https://github.com/fincore-lang/avr), [`rp2040`](https://github.com/fincore-lang/rp2040), [`flash`](https://github.com/fincore-lang/flash), [`pi`](https://github.com/fincore-lang/pi)
- Data & Messaging: [`pg`](https://github.com/fincore-lang/pg), [`kafka`](https://github.com/fincore-lang/kafka), [`protobuf`](https://github.com/fincore-lang/protobuf), [`streams`](https://github.com/fincore-lang/streams)
- Graphics & Apps: [`window`](https://github.com/fincore-lang/window), [`vulkan`](https://github.com/fincore-lang/vulkan), [`tetris`](https://github.com/fincore-lang/tetris)

## Build, Test & CLI

```sh
make bootstrap      # 3-stage native fixed point (finc1 -> finc2 == finc3) + integration corpus
make test-compiler  # run all compiler native unit tests
make test-std       # run all 20 std/* native unit test packages
make test-examples  # build and verify all examples/*.fc (ELF64 + RP2040)
make ci             # lint + bootstrap Go tests + corpus + compiler + std + examples + 3-stage fixed point

# Self-hosted CLI subcommands:
bin/finc build -o /tmp/echo examples/tcp_echo.fc          # zero-toolchain static ELF64
bin/finc build -g -o /tmp/echo examples/tcp_echo.fc       # native DWARF v4 debug info
bin/finc build --target=windows_amd64 -o finc.exe ./compiler
bin/finc build --target=web -o app.html ./examples/universal_gpu
bin/finc check --json ./compiler                          # totality, proof & invariant report
bin/finc graph --format=datalog ./compiler                # export semantic graph as Datalog facts
bin/finc mem ./compiler                                   # static WCSE stack & RAM certificate
bin/finc studio --port=7700 ./compiler                    # interactive 5-lens Living Studio
bin/finc test --sim --runs=100 --chaos=25 ./std/sim       # deterministic chaos simulation
bin/finc watch --live ./examples/universal_gpu            # live native CPU + GPU hot-reload
bin/finc lsp                                              # built-in LSP server
```
