# FinCore

**FinCore** (`v0.11.0`) is a finitist systems programming language with **Go ergonomics** that compiles directly to **standalone native machine code** with **zero external toolchain** — **no `libc`, no garbage collector, no runtime VM, no `gcc`/`clang`/`lld`**.

Read the full language manifesto, mathematical foundations, and roadmap in [`VISION.md`](VISION.md).

## Core Principles

| Classical limit | FinCore rule |
| :--- | :--- |
| Girard–Hurkens paradox (`Type : Type`) | Strict split between **provably terminating Layer-2 total functions** (`func`), **fuel-bounded `comptime`**, and orthogonal **`with Div`** (potential non-termination) / **`with Unsafe`** (raw memory/FFI) effects. |
| Cantor-style diagonalization | **Stratified intensional type codes** (`Code n` / `El`) and **statically bounded capacities** (`E3014` on `NewArena`, `NewScope`, `NewFiberScope`, `NewParScope`). |
| Parametricity vs. ambient authority | **Zero ambient authority** via scoped OS capability values (`Syscall`, `FS`, `Net`, `Exec`, `Stdio`, `Clock`, `Env`, `Signals`), user-defined `scoped type`, **package-level capability ceilings** (`package foo pure` / `package foo with ...`, `E5004`), and **linear resources** closed exactly once (`E3003`–`E3005`). |

## Highlights (`v0.11.0`)

- **Zero External Toolchain (8 Targets Built-In):**
  - **Linux x86-64 ELF64** (static & zero-gcc dynamic linker + native DWARF v4 `-g` debug info)
  - **Windows x86-64 PE32+** (cross-compiled `.exe` directly from Linux, zero MinGW/MSVC)
  - **RP2040 / ARM Cortex-M0+ Thumb-2** (native `.uf2` images + WCSE 264 KiB SRAM budget verifier)
  - **AVR / ATmega32U4** (native Intel `.hex` + built-in `finc flash` AVR109 serial uploader)
  - **WebAssembly 1.0 + WASI** (`.wasm`)
  - **GPU Shaders & WebGPU** (`--target=spirv` SPIR-V 1.3, `--target=wgsl`, `--target=web` self-contained WebGPU+WASM HTML5 bundle)
  - **Live Native CPU + GPU Hot-Reload** (`--hot-reload`, `--hot-patch`, `finc watch --live`)
- **97.2% Layer-2 Total Self-Hosted Compiler:**
  - `compiler/` (~51.5k LOC across **22 acyclic packages**) self-compiles to a **bit-for-bit 3-stage fixed point** (`stage2.s == stage3.s`, `finc2 == finc3`).
  - `1,172 / 1,206` functions+methods are provably terminating Layer-2 total (`4,836` call edges, `1,979` bounds checks statically proven).
  - **5 core compiler packages are sealed with `package <name> pure`** (`pool`, `syntax`, `types`, `codegen`, `analysis` — 865 pure total functions, 0 `Div`, 0 `Unsafe`, 0 OS capabilities), `0` cross-package cycles, and `Exec` is isolated strictly to `cmd/run`, `cmd/test`, and `cmd/get`.
- **Compile-Time Soundness & Architecture Invariants:**
  - `E2006`: package import cycles forbidden.
  - `E2016` / `E2017`: unused private top-level functions and Go-style cross-package unexported symbol/field/method/type access forbidden.
  - `E3010`–`E3014`: static data-race detection, `Unsafe` boundary enforcement, deterministic `ParScope` checks, 32 KiB fiber stack overflow WCSE proofs, and bounded arena/scope capacities.
  - `E4002` / `E4004`: $O(V+E)$ Kosaraju SCC totality prover + integer type-checked `decreases(expr)`.
  - `E5001` / `E5004` / `E5005`: orthogonal `Div` vs `Unsafe` enforcement, package capability ceilings (`package ... pure` / `with ...`), and rejection of unnecessary `with Div` or unused OS capability parameters.
- **Language Features:** Algebraic effects (`effect`/`with`/`handle`) & one-shot linear continuations (`resume`), indexed dependent array types (`[m + n]T`) with `where` refinement proofs & bounds-check elimination, immutable views (`const []T`, `const *T`, `strView`), compile-time embedding (`embed`/`embedBytes`), bounded scoped `Arena`, M:N `epoll` Fiber Scheduler (`NewFiberScope`), deterministic parallel workers (`NewParScope`), lock-free `Atomic[T]`, shallow generic constraints (`Equal`/`Ordered`/`Numeric`), typestates & session protocols, and `finc.mod` + SHA-256 `finc.lock` modules.
- **FinCore Living Studio (`finc studio`):** Built-in zero-dependency interactive compiler inspector with 5 lenses, including **Relational Insights (Datalog)** (`dead(F)`, `file_cycle(A,B)`, `div_root(F)`, `reaches_cap(F,"Exec")`, `hub(F,N)`, `pure_candidate(File)`), shortest capability witness paths, and package DAG explorer.
- **Deterministic Chaos Simulation (`finc test --sim`):** Seed-reproducible virtual-clock/fault-injection testing (`std/sim`).

## Self-Hosting Bootstrap & Modular Compiler Architecture

`bootstrap/seed/finc_seed.s.gz` is a rolling native assembly seed (zero Go required for self-hosting). `bootstrap/cmd/finc0` (Go) is permanently frozen at v0.1 Native.

```text
bootstrap/seed/finc_seed.s.gz ──► finc_seed ──► finc1 ──► finc2 == finc3 (bit-for-bit fixed point)
```

`compiler/` is a clean, strictly acyclic 22-package module (`module finc`):

```text
compiler/
├── finc.mod                  # module finc
├── main.fc                   # thin CLI dispatcher (package main)
├── pool/                     # package pool pure         (arenas, string interner, diags, overlays, float)
├── syntax/                   # package syntax pure       (lexer, ast, parser)
├── types/                    # package types pure        (type system, layout, effects, capabilities)
├── sema/                     # package sema with FS, Env (resolve, comptime, prove, check, mod, embed)
├── codegen/                  # package codegen pure      (x64 MIR/par/asm, ELF64, PE32+, Wasm, WGSL, SPIR-V, Thumb-2, AVR, web, hot)
├── analysis/                 # package analysis pure     (semantic graph collector, WCSE memory analyzer)
├── cli/                      # package cli with Stdio    (text & JSON diagnostic formatting)
└── cmd/                      # CLI subcommands with minimal per-package capability ceilings:
    ├── build/                #   FS, Env, Stdio, Div (0 Exec)
    ├── check/ parse/ fmt/ init/ graph/ mem/  # FS, Env, Stdio (0 Div, 0 Exec)
    ├── studio/               #   Net, Clock, Signals, FS, Env, Stdio, Div (0 Exec)
    ├── lsp/                  #   Stdio, Env, FS, Div (0 Exec)
    ├── watch/ flash/         #   FS, Clock, Env, Stdio, Div (0 Exec)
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

See [`examples/tcp_echo.fc`](examples/tcp_echo.fc), [`examples/universal_gpu/`](examples/universal_gpu/), [`examples/living_studio/`](examples/living_studio/), and [`docs/guide.md`](docs/guide.md).

## Repository Layout

```text
VISION.md              Language manifesto, type-theoretic foundations, and roadmap
compiler/              Self-hosted native compiler in 100% FinCore (22 acyclic packages, v0.11.0)
bootstrap/             Rolling native seed (bootstrap/seed/) + frozen Stage-0 Go bootstrap (finc0)
runtime/linux_amd64/   Pure x86_64 Linux syscall runtime (sys, fmt, net, scope, fiber, effect — zero libc/GC)
runtime/windows_amd64/ Pure x86_64 Win64 PE32+ runtime (kernel32/ws2_32 — zero MinGW/MSVC)
std/                   35 zero-GC stdlib packages (http, net, os, sql, pg, datalog, lens, sim, hot, gpu, avr, json, crypto, ...)
examples/              Native ELF64, Win64, WebGPU, Wasm32, RP2040, AVR, hot-reload, and Living Studio demos
testdata/              Conformance & integration suite (pass/, fail/, v07/ 76 tests, integration/)
docs/                  Language guide, design decisions, stdlib & runtime references
```

## Build, Test & CLI

```sh
make bootstrap      # 3-stage native fixed point (finc1 -> finc2 == finc3) + integration corpus
make test-examples  # build and verify all examples/*.fc (ELF64 + RP2040)
make ci             # lint + bootstrap Go tests + corpus + examples + 3-stage fixed point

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
