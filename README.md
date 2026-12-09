# FinCore

**FinCore** (`v0.49`) is a finitist systems programming language with **Go ergonomics** and **zero `unsafe` keyword** that compiles directly to **standalone native machine code** with **zero external toolchain** — **no `libc`, no garbage collector, no runtime VM, no `gcc`/`clang`/`lld`**.

Read the full language manifesto, mathematical foundations, and roadmap in [`VISION.md`](VISION.md).

## Core Principles

| Classical limit | FinCore rule |
| :--- | :--- |
| Girard–Hurkens paradox (`Type : Type`) | Clean 2-tier totality lattice: **provably terminating Layer-2 total functions** (`func`, default) < **`with Guarded`** (productive coinduction `▷`, `E4006`), plus fuel-bounded `comptime` and orthogonal **`with FFI`** (external C/DLL ABI) / **`with Globals`** (mutable global state) effects. |
| Cantor-style diagonalization | **Stratified intensional type codes** (`Code n` / `El`), **zero hidden heap/string arenas** (`string` is a zero-alloc `const []byte` newtype), and **statically bounded capacities** (`E3014` on `NewArena`, `NewScope`, `NewFiberScope`, `NewParScope`). |
| Parametricity vs. ambient authority | **Zero ambient authority & zero `unsafe`:** scoped OS capability values (`Syscall`, `FS`, `Net`, `Exec`, `Stdio`, `Clock`, `Env`, `Signals`, `Mem`, `MMIO`), typed **`extern "syscall:NR"`** kernel ABI contracts with **`where`** pre/post-conditions, **`opaque type`** encapsulation, **first-class user-defined `type Name capability { ... }`** (`E5006`, e.g. `std/cap.ReadOnlyFS`), **package-level capability ceilings** (`package foo pure` / `package foo with ...`, `E5004`), and **linear resources** (`FD`, `MemMap`, `Thread`) closed exactly once (`E3003`–`E3005`). |

## Highlights (`v0.49`)

- **Zero-`unsafe` Typed Kernel/Hardware ABI & `opaque` Encapsulation (`v0.48`–`v0.49`):**
  - **No `unsafe` keyword anywhere in the language:** `unsafe {}`, `with Unsafe`, `Syscall.Raw6`, `ptrAddr`, `memRead*`/`memWrite*`, `mmioRead*`/`mmioWrite*`, and `.fci` sidecar files are completely eliminated.
  - **Typed `extern "syscall:NR"` + `where` ABI contracts:** Kernel syscalls declare exact typed pointers/slices (flattened to atomic `(ptr, len)` pairs), linear `FD` handles, `where` pre-conditions (`E2013`), and return `where` post-conditions (`(n i64 where n <= i64(len(buf)))`) that discharge slice bounds checks (`buf[:usize(n)]`) statically.
  - **First-class `opaque type` & `MMIO` algebraic effect:** Encapsulation (`opaque type Conn struct { ... }`) and package capability ceilings live directly in `.fc` files; bare-metal register access uses the `MMIO` effect (`Read8`/`Write8`/`Read32`/`Write32`).
  - **Scoped `with FFI` for C/GPU/Win32 libraries:** External C/DLL/Vulkan/Web calls require `with FFI` (`E3011`) and support typed `*T` / `[]T` parameters with `where` size invariants.

- **First-Class Capabilities & Guarded Productivity (`v0.35.0`–`v0.39.2`):**
  - **User-defined `type Name capability { ... }` (`E5006`):** Non-forgeable, non-global capability attenuation tokens (e.g. `std/cap.ReadOnlyFS`) that integrate with `package ... with` ceilings (`E5004`/`E5005`) and cannot be forged via struct/array literals or uninitialized locals.
  - **2-Tier Totality Lattice (`Total` < `with Guarded`, `E4006`):** `Div` and `driver` are removed. Every non-total loop and recursive/mutually-recursive cycle in `with Guarded` must cross a productive `▷` step (blocking I/O, `Clock.Sleep`, `FiberPark`/`FiberYield`, blocking `select`, algebraic effect op, or productive `Guarded` call), catching 100% CPU spin bugs at compile time.
  - **Event-Driven Fibers Across All Targets (`v0.37.0`–`v0.38.1`):** Race-free `FiberPark`/`FiberParkTimeout`/`FiberWake` across Linux x86-64 (`epoll`/futex), Win64, RP2040 Cortex-M0+ Thumb, and AVR ATmega32U4 (`SLEEP` idle + Flash LPM `.rodata` + WCSE statically-sized fiber stacks), plus ISR-safe `std/chan.Signal` and zero-busy-spin `select`.

- **Zero-Alloc Strings, Datalog `[auto]byte` Synthesis & Streaming I/O (`v0.32.0`–`v0.34.2`):**
  - **Zero hidden `_fc_str_arena`:** `string` is a zero-alloc newtype over `const []byte` (`strView` removed), with tightened pointer/closure/stack-view escape analysis.
  - **Compile-Time Datalog `[auto]byte` Synthesis & W3016/W3017 Audit:** Interprocedural value-flow reachability classifies buffers (`PURE` / `SINGLE` / `STREAM` / `CACHE`) with per-buffer CPUID `Mem.L2CacheBytes()` tuning and synthesizes hardware-optimal sizes before codegen.
  - **Multi-GB O(1)-RAM Stdlib:** `std/bufio` (streaming `Reader`/`Writer`/`CopyRange`/`CopyFile`), `std/paged` (pure Layer-2 Total 2-source LRU `PageCache` + 2-layer `WalLog`), `std/wal` (`FS` paging/WAL driver), `std/fuzzy`, and comptime-specialized `std/json.Marshal*`.
  - **Streaming ELF64/PE32+/asm linker:** Cuts ~101 MiB `.bss` from the self-hosted compiler.

- **100% Unified Typed MIR & Full-Featured LSP (`v0.30.0`–`v0.39.0`):**
  - **100% MIR on x86-64 (legacy AST codegen deleted):** Unified typed MIR (`package mir pure`) with SROA, devirtualization, CSE, LICM, BCE, XMM/register promotion, and a 4-level property/differential test suite across x86-64, AVR VM, and RP2040 Thumb emulator.
  - **Built-in `finc lsp`:** Multi-file package resolution, cross-package Go-to-Definition (lazily materializing embedded `std/*` & `std/builtin`), module-wide References, Hover, Rename, DocumentSymbol, and Completion.

- **Zero External Toolchain (8 Targets Built-In):**
  - **Linux x86-64 ELF64** (static & zero-gcc dynamic linker + native DWARF v4 `-g` debug info)
  - **Windows x86-64 PE32+** (cross-compiled `.exe` directly from Linux, zero MinGW/MSVC, with 4 KiB guard-page stack probing)
  - **RP2040 / ARM Cortex-M0+ Thumb** (native `.uf2` images, cooperative fibers, WCSE 264 KiB SRAM verifier; board drivers in [`fincore-lang/rp2040`](https://github.com/fincore-lang/rp2040))
  - **AVR / ATmega32U4** (native Intel `.hex` codegen, Flash LPM `.rodata`, WCSE cooperative fibers, in-process AVR VM; board drivers in [`fincore-lang/avr`](https://github.com/fincore-lang/avr), standalone uploader in [`fincore-lang/flash`](https://github.com/fincore-lang/flash))
  - **WebAssembly 1.0 + WASI** (`.wasm`)
  - **GPU Shaders & WebGPU** (`--target=spirv` SPIR-V 1.3, `--target=wgsl`, `--target=web` self-contained WebGPU+WASM HTML5 bundle)
  - **Live Native CPU + GPU Hot-Reload** (`--hot-reload`, `--hot-patch`, `finc watch --live`)

- **Compile-Time Soundness & Architecture Invariants:**
  - `E2006`: package import cycles forbidden.
  - `E2016` / `E2017`: unused private top-level functions and cross-package unexported symbol/field/method/type access forbidden.
  - `E3010`–`E3014`: static data-race detection, `FFI` boundary enforcement (`E3011`), deterministic `ParScope` checks, $O(V+E)$ Kosaraju SCC WCSE stack proofs, and bounded arena/scope capacities.
  - `E4002` / `E4004` / `E4006`: $O(V+E)$ Kosaraju SCC totality prover (T1–T3), integer type-checked `decreases(expr)`, and static `with Guarded` productivity verifier (loops + self/mutual recursion).
  - `E5001` / `E5004` / `E5005` / `E5006`: orthogonal `Guarded` vs `FFI` vs `Syscall` vs `Globals` enforcement, package capability ceilings (`package ... pure` / `with ...`), rejection of unnecessary `with Guarded` or unused capability parameters/ceilings, and non-forgeable user `capability` types.
  - `E6001`: strict backend guard rejecting any unsupported AST/MIR construct rather than silently dropping it.

- **Language Features:** Algebraic effects (`effect`/`with`/`handle`) & one-shot linear continuations (`resume`), indexed dependent array types (`[m + n]T`) with `where` refinement proofs & bounds-check elimination, immutable views (`const []T`, `const *T`, zero-alloc `string` ↔ `const []byte`), comptime reflection & specialization (`typeKind`, `hasMethod`, `fieldCount`, `fieldRef`), compile-time embedding (`embed`/`embedBytes`), bounded scoped `Arena`, event-driven M:N Fiber Scheduler (`NewFiberScope`), deterministic parallel workers (`NewParScope`), lock-free `Atomic[T]`, shallow generic constraints (`Equal`/`Ordered`/`Numeric`), typestates & session protocols, Go-style `select`, dataflow pipe `|>`, `datalog[...]` / `flow[...]` blocks, and `finc.mod` + SHA-256 `finc.lock` modules.
- **FinCore Living Studio (`finc studio`):** Built-in zero-dependency interactive compiler inspector with 5 lenses, including **Relational Insights (Datalog)**, shortest capability witness paths, and package DAG explorer.
- **Deterministic Chaos Simulation (`finc test --sim`):** Seed-reproducible virtual-clock/fault-injection testing (`std/sim`).

## Self-Hosting Bootstrap & Modular Compiler Architecture

`bootstrap/seed/finc_seed.s.gz` is a rolling native assembly seed (zero Go required for self-hosting). `bootstrap/cmd/finc0` (Go) is permanently frozen at v0.1 Native.

```text
bootstrap/seed/finc_seed.s.gz ──► finc_seed ──► finc1 ──► finc2 == finc3 (bit-for-bit fixed point)
```

`compiler/` (~101k LOC across **29 acyclic packages**, `module finc`) self-compiles to a **bit-for-bit 3-stage fixed point** (`stage2.s == stage3.s`, `finc2 == finc3`) and embeds all `runtime/{linux,windows}_amd64/*.s` and `std/*` packages directly in `.rodata` via `package bundle pure`:

```text
compiler/
├── finc.mod                  # module finc
├── main.fc                   # thin CLI dispatcher (package main)
├── version/                  # package version pure          (build version string via --define)
├── bundle/                   # package bundle pure           (embedded runtime/*.s + std/* archives in .rodata)
├── pool/                     # package pool pure             (arenas, string interner, diags, overlays, float)
├── syntax/                   # package syntax pure           (lexer, ast, parser, parallel lexer)
├── types/                    # package types pure            (type system, layout, effects, capabilities)
├── analysis/                 # package analysis pure         (semantic graph collector, WCSE & Datalog I/O analyzer)
├── mir/                      # package mir pure              (unified typed MIR, lowering, opt/verify, EvalVM)
├── store/                    # package store with Globals    (.bss arena backing for upper compiler stages)
├── sema/                     # package sema with FS, Env     (resolve, comptime, spec, prove, guarded, auto_buf, check)
├── codegen/                  # package codegen               (MIR->x64/Wasm32/Thumb/AVR/WGSL/SPIR-V, ELF64, PE32+, web, hot)
├── cli/                      # package cli with Stdio        (text & JSON diagnostic formatting, CLI flags; 0 Globals)
└── cmd/                      # CLI subcommands with minimal per-package capability ceilings:
    ├── init/ fmt/ parse/     #   FS, Env, Stdio (0 Guarded, 0 Exec, 0 Globals)
    ├── check/ graph/ mem/    #   FS, Env, Stdio, Globals (0 Guarded, 0 Exec)
    ├── audit/ doc/ explain/ query/
    ├── build/                #   FS, Env, Stdio, Globals (0 Exec)
    ├── studio/               #   Net, Clock, Signals, FS, Env, Stdio, Guarded, Globals (0 Exec)
    ├── lsp/                  #   Stdio, Env, FS, Guarded, Globals (0 Exec)
    ├── watch/                #   FS, Clock, Env, Stdio, Guarded, Globals (0 Exec)
    └── run/ test/ get/       #   only subcommands holding Exec
```

## Example

```go
// Layer 2 Total: the compiler proves this terminates (slice-shrink rule T2)
func writeAll(ctx Context, conn Conn, data const []byte) error {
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
compiler/              Self-hosted native compiler in 100% FinCore (29 acyclic packages, 7 pure core packages, 100% MIR on x86-64, v0.39.2)
bootstrap/             Rolling native seed (bootstrap/seed/) + frozen Stage-0 Go bootstrap (finc0)
runtime/linux_amd64/   Pure x86_64 Linux syscall runtime (sys, fmt, net, scope, fiber, effect — zero libc/GC)
runtime/windows_amd64/ Pure x86_64 Win64 PE32+ runtime (kernel32/ws2_32 — zero MinGW/MSVC)
std/                   58 zero-GC stdlib packages (assets, audio, bufio, builtin, cap, chan, crypto/*, datalog, durable, ecs, flag, flow, fuzzy, gpu, hot, http, json, lens, net, os, paged, sim, sql, wal, ...)
examples/              Native ELF64, Win64, WebGPU, Wasm32, RP2040, AVR, hot-reload, games (SOLARIS/Neon Racer/Swarm Arena/Alchemy Sand), and Living Studio demos
testdata/              Conformance & integration suite (pass/, fail/, v07/, integration/)
docs/                  Language guide, design decisions, stdlib & runtime references
```

## Ecosystem Repositories (`github.com/fincore-lang`)

- Developer Tools & Editors: [`edit`](https://github.com/fincore-lang/edit), [`pi`](https://github.com/fincore-lang/pi)
- Hardware & Embedded: [`avr`](https://github.com/fincore-lang/avr), [`rp2040`](https://github.com/fincore-lang/rp2040), [`flash`](https://github.com/fincore-lang/flash)
- Data & Messaging: [`pg`](https://github.com/fincore-lang/pg), [`kafka`](https://github.com/fincore-lang/kafka), [`protobuf`](https://github.com/fincore-lang/protobuf), [`streams`](https://github.com/fincore-lang/streams)
- Graphics, Audio & Apps: [`window`](https://github.com/fincore-lang/window), [`audio`](https://github.com/fincore-lang/audio), [`vulkan`](https://github.com/fincore-lang/vulkan), [`tetris`](https://github.com/fincore-lang/tetris)

## Build, Test & CLI

```sh
make bootstrap      # 3-stage native fixed point (finc1 -> finc2 == finc3) + integration corpus
make test-compiler  # run all compiler native unit tests
make test-std       # run all std/* native unit test packages
make test-examples  # build and verify all examples/*.fc (ELF64 + RP2040)
make ci             # lint + bootstrap Go tests + corpus + compiler + std + examples + 3-stage fixed point

# Self-hosted CLI subcommands:
bin/finc build -o /tmp/echo examples/tcp_echo.fc          # zero-toolchain static ELF64
bin/finc build -g -o /tmp/echo examples/tcp_echo.fc       # native DWARF v4 debug info
bin/finc build --target=windows_amd64 -o finc.exe ./compiler
bin/finc build --target=web -o app.html ./examples/universal_gpu
bin/finc check --json ./compiler                          # totality, proof & invariant report
bin/finc graph --format=datalog ./compiler                # export semantic graph as Datalog facts
bin/finc mem ./compiler                                   # static WCSE stack, RAM & I/O buffer certificate
bin/finc studio --port=7700 ./compiler                    # interactive 5-lens Living Studio
bin/finc test --sim --runs=100 --chaos=25 ./std/sim       # deterministic chaos simulation
bin/finc watch --live ./examples/universal_gpu            # live native CPU + GPU hot-reload
bin/finc lsp                                              # built-in LSP server
```
