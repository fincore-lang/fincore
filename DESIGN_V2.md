# FinCore v2.0 Language Evolution Plan: The Ideal Universal `fMIR` Showcase

> **Goal:** Make FinCore simultaneously **more pleasant and concise to write than Go / ZeroGo** and **far stronger in static mathematical guarantees**, serving as the flagship frontend demonstrating every capability of the language-agnostic [`fmir`](https://github.com/fincore-lang/fmir) + [`fsolve`](https://github.com/fincore-lang/fsolve) + [`fverify`](https://github.com/fincore-lang/fverify) + [`fcodegen`](https://github.com/fincore-lang/fcodegen) compiler infrastructure — without leaking any language-specific opcodes into `fMIR`.

---

## 1. Design Thesis: Why FinCore + Universal `fMIR`

Go (and therefore ZeroGo) was designed around a tracing GC and runtime checks; ZeroGo has to *infer* static properties (lifetimes, linearity, bounds, purity, capabilities) post-hoc from imperative Go code.

FinCore does the opposite: it makes **deterministic memory, mathematical contracts, algebraic effects, and zero-cost capabilities** first-class, ergonomic language constructs that lower 1-to-1 into universal core `fMIR` (`OpRegion*`, `OpAllocLinear`/`OpIsUnique`, `OpContStart/Yield/Resume`, `OpAssume`/`OpAssert`, `OpTrustBoundary`, `OpSyscall`) and compile natively across all 8 zero-toolchain `fcodegen` backends (`x64` ELF64/PE32+, `aarch64`, `riscv64`, `wasm32`, `rp2040`, `avr`, `wgsl`).

---

## 2. Ergonomics: Fixing Every Pain Point Compared to Go / ZeroGo

These are concrete friction points observed while writing thousands of lines of real compiler/solver code in FinCore:

### E1. Automatic Termination Inference for Monotonic Loops
- **Current pain:** Simple loops like `for c.scopeCount > target { c.scopeCount-- }` trigger `E4002` and force noisy boilerplate (`for step := usize(0); step < Max && ...; step++`).
- **v2.0 design:** Feed loop header guards and induction updates into `fverify`'s VRange/CHC ranking-function synthesizer. Any loop with a strictly decreasing/increasing bounded variant is proven Layer-2 Total automatically. Explicit `decreases(...)` is required only for non-obvious recursion or exported contracts.

### E2. Proof-Checked Indexing Without `usize(...)` Cast Noise
- **Current pain:** Indexing slices/arrays requires `a[usize(i)]` and frequent `u32(len(b))` / `i64(x)` casts.
- **v2.0 design:**
  - Any integer index `i` proven `0 <= i < len(a)` by `fverify` VRange/CHC indexes `a[i]` directly without an explicit `usize(...)` cast **and** with the runtime bounds check elided (`PFBoundsProven`).
  - Safe lossless widening (`u8 -> u16 -> u32 -> u64`, `i32 -> i64`) in non-ambiguous contexts; narrowing remains explicit.

### E3. Lexical `region` String Interpolation & Formatting (Zero GC, Zero Heap)
- **Current pain:** Formatting strings requires manual fixed stack buffers (`var buf [256]byte; n := formatTo(...)`).
- **v2.0 design:** Built-in `region r { ... }` blocks backed directly by `fmir`'s `OpRegionEnter` / `OpRegionAlloc` / `OpRegionExit`:
  ```go
  region r {
      msg := r.fmt("cannot find `${name}` in package `${pkg}`")
      io.WriteStderr(msg)?
  } // O(1) bulk stack/arena rewind — 0 GC, 0 individual frees
  ```

### E4. Ergonomic Zero-GC Collections (`Vec[T]`, `Map[K, V]`) via Perceus FBIP
- **Current pain:** Code manually pairs `[MaxN]T` arrays with `Count` integers.
- **v2.0 design:** Standard `Vec[T]` and `Map[K, V]` backed by `fmir`'s `OpAllocLinear` + `OpDealloc` + `OpIsUnique` (**Perceus Functional-But-In-Place**) or explicit `region` arenas:
  - Single-owner `Vec[T]` grows via `mmap` slabs and deterministically frees at last use (0 RC, 0 GC).
  - Shared `Vec[T]` checks `OpIsUnique` to mutate in place when refcount == 1.

### E5. Non-Null by Default + Tagged Unions (`enum`) + Exhaustive `match` + `?`
- **Current pain:** Go-style `(val, bool)` / `if err != nil` verbosity and nullable raw pointers.
- **v2.0 design:**
  - `*T` is non-null by default; nullable pointers are explicitly `?(*T)` / `Option[T]`.
  - Algebraic data types (`enum`) with exhaustive `match`:
    ```go
    enum Result[T, E] { Ok(T), Err(E) }
    ```
  - `?` propagates both `Result[T, E]` and `Option[T]`, cutting Go error-handling boilerplate in half while guaranteeing zero unhandled errors and zero nil dereferences.

### E6. Zero-Boilerplate Ownership (No Rust `'a` Lifetime Syntax)
- Three clear, lightweight modifiers (`own`, `mut`, `ref`) + lexical `region` blocks.
- `fverify`'s Andersen points-to + RustHorn prophecy checker (`prophecy.fc`) verifies alias exclusivity and escape safety automatically without lifetime annotations.

### E7. Effect-Oriented `main`: User `default handler`, `Exit` Effect & Granular OS Effects
*(Inspired by Flix's evolution of `main` — `def main(): Unit \ { ... }` with default handlers)*
- **Current friction:**
  - `_fc_entry` (`emitInitMainCapParam`) only auto-injects built-in OS capabilities (`Stdio`, `FS`, `Env`, `Net`, ...); user/library effects (`effect Logger`, `effect Http`, `effect Metrics`) cannot declare a `default handler` for `main`.
  - `main` has a special `error` return path that can only signal exit status `0` or `1`, while arbitrary exit codes require `sys.Exit(code)` (which terminates the process and cannot be intercepted in unit tests).
  - `FS` bundles read and write/delete permissions into one coarse capability, weakening supply-chain audit granularity.
  - Two styles coexist for `main`: explicit capability parameters `func main(io Stdio, fs FS, env Env)` and effect clauses `func main() with Stdio, FS, Env`.
- **v2.0 design:**
  1. **Package-scoped `default handler` for library effects:** Any `effect E` may declare a single `default handler` in the same package (no orphan ambiguity). `func main() with Logger, Http, Stdio` automatically wires each effect's default handler in `_fc_entry`, while tests override any of them cleanly with `handle`.
  2. **`Exit` as a first-class effect:** Replace ad-hoc exit-code plumbing with `effect Exit { exit(code i32) -> ! }` backed by a default handler (`SYS_exit_group` / `ExitProcess`). `main` returns `void` (or `error` sugar), can exit with any status code, and unit tests intercept `Exit` via `handle` without killing the test runner.
  3. **Granular OS sub-effects (`FsRead` / `FsWrite`):** Split coarse `FS` into `FsRead` and `FsWrite` (with `FS` as an effect alias `{FsRead, FsWrite}`), so `package ... with FsRead` / `func main() with FsRead` statically proves read-only filesystem access for supply-chain auditing.
  4. **Unified `with`-effect `main`:** Converge on `func main() with ...` as the idiomatic entry signature, eliminating boilerplate capability threading while keeping `_fc_entry` as the single uniform injection point.

---

## 3. Static Guarantees: Showcasing Every Superpower of `fMIR`

| `fMIR` / `fSolve` / `fVerify` / `fCodegen` Feature | FinCore v2.0 Surface Syntax | Static Guarantee |
|---|---|---|
| **Refinement Types** (`OpAssume`/`OpAssert`, `fsolve` BV/CHC) | `type NonZero = i64 where self != 0`<br>`type NonEmpty[T] = []T where len(self) > 0` | Compile-time proof of 0 div-by-zero & 0 OOB before codegen (`PFNoPanic`, `PFBoundsProven`) |
| **Linear Resource Typestate** (`fverify` linear + `prophecy.fc`) | `linear type File { open -> closed }`<br>`func Close(consume f File)` | Mathematical proof of 0 resource leaks, 0 double-close, 0 use-after-close |
| **Algebraic Effects & One-Shot Continuations** (`OpContStart/Yield/Resume`) | `effect Yield[T] { yield(v T) }`<br>`handle gen() { yield(v) => resume(...) }` | Zero-heap generators, cooperative fibers, clean DI & mock-free testing |
| **Capability Security via Effects** (`with Pure / FS / Net / Exec`) | `func Parse(b []byte) AST pure` | Supply-chain isolation: a `pure` package cannot open sockets/files even transitively |
| **Formal Contracts & Float/NN Bounds** (`fsolve` RUP + `gamma-crown`) | `requires x in [0.0, 1.0]`<br>`ensures res >= 0.0` | Verified numerical/DSP/NN bounds exported in `fmir-evidence-v1` JSON |
| **Temporal State-Machine Specs** (`fverify/tla_bfs.fc`) | `invariant count <= cap`<br>`action Step() { ... }` | Bounded BFS model checking of protocol invariants & deadlock freedom |
| **Proof-Gated Heterogeneous Targets** (`fcodegen` WGSL / ARM64 / RISC-V / Wasm / RP2040 / AVR) | `gpu func saxpy(a f32, x, y []f32)` | Same verified source compiles directly to WebGPU WGSL shaders or MCU firmware |
| **Translation Validation & CI Domination Gate** (`fcodegen/x64/tv.fc`, `fverify/gate.fc`) | `finc verify --gate=strict ./...` | Per-instruction RUP equivalence proofs + zero-regression verification gate |

---

## 4. Target Syntax Preview

```go
package stats pure

type NonEmpty[T] = []T where len(self) > 0

func average(xs NonEmpty[f64]) f64
    requires all(xs, isFinite)
    ensures  isFinite(self)
{
    var sum f64 = 0.0
    for i := 0; i < len(xs); i++ { // auto-proven terminating; 0 bounds checks; no usize(i)
        sum += xs[i]
    }
    return sum / f64(len(xs))      // 0 div-by-zero (len(xs) > 0 proven by fsolve)
}

linear type Handle { open -> closed }

func loadConfig(path str) Result[Config, IOErr] with FS {
    region r {
        raw := fs.readAll(r, path)?
        return parseConfig(raw)    // `pure` -> statically cannot touch FS/Net
    }                              // O(1) bulk region rewind
}
```

---

## 5. Phased Implementation Roadmap (Post-ZeroGo `fMIR` Unification)

1. **Phase V2-A — Full `fincore` Backend Cutover to `fmir` + `fcodegen` (*Complete — 100% of x86-64 & Win64 on `fMIR` in v0.57.0, 100% legacy x64 code deleted in v0.58.0*):**
   - O(1)-memory per-function streaming pipeline (`fmir v0.3.4` + `fcodegen v0.7.19` + `compiler/mir/fmir_stream.fc`, `fmir_effect.fc`, `fmir_os_rt.fc`, `fmir_reflect.fc`) handles **100% of x86-64 & Win64 builds** with all ~19,500 lines of legacy x64 codegen/linkers (`x64_*.fc`, `elf_link.fc`, `pe_link.fc`, `hot.fc`, `codegen_{call,effect,expr}.fc`, `X64State`, `runtime/windows_amd64/*.s`) permanently deleted:
     - Static Linux ELF64 & Windows PE32+ binaries (including native Win32 `CreateThread` OS threading and 3-stage bit-for-bit self-hosting `finc2 == finc3`).
     - Full DWARF v4 `-g` (`.debug_abbrev`, `.debug_info`, multi-file `.debug_line`, `.symtab` `st_size`).
     - Zero-toolchain Dynamic C FFI (`-l<lib>`, `extern "C"`, Linux `PT_DYNAMIC/PLT/GOT` + Win64 multi-DLL `.idata` IAT).
     - Live CPU & GPU Shader Hot-Reload (`--hot-reload` `.hotsym` + `--hot-patch` `.fcpatch`, pure-fMIR atomic patch loader).
     - Self-contained `--emit-asm` streaming GAS emitter & zero-runtime-asm rolling seed (`bootstrap/seed/finc_seed.s.gz`).
     - Static WCSE memory analysis (`finc mem`, `finc graph --mem`, `finc studio`) runs directly on typed MIR (`AnalyzeProgramMIR`) with zero assembly generation.
2. **Phase V2-B — Ergonomics Wave 1 (Immediate Joy — *Shipped*):**
   - Automatic monotonic loop termination inference (`E4002` elimination for simple loops).
   - Proof-checked indexing without `usize(...)` casts (`a[i]` when `0 <= i < len(a)`) + lossless same-sign integer widening.
   - Lexical `region r { ... }` blocks (`r.Bytes`, `r.Fmt`, `r.Alloc[T]`, `r.Slice[T]`) + zero-globals self-hosted `finc` & `zerogo`.
3. **Phase V2-C — Algebraic Types & Zero-GC Collections (*Complete in v0.59.0*):**
   - Region-scoped dynamically growing `DynVec[T]`, `DynU64Map[V]`, `DynStrMap[V]` (*shipped in `std/vec`, `std/maps`*).
   - First-class `?T` optional type syntax (canonical 2-variant `None`/`Some(T)` sum type, `?*T` nullable pointers vs non-null `*T`, `??` lazy null-coalescing, `some(x)`/`none`, `?` propagation, `.IsSome()`/`.IsNone()`/`.UnwrapOr()`, `sizeOf[T]()`, and generic `Drop()` AutoDrop).
   - Perceus FBIP (`OpAllocLinear`/`OpRetain`/`OpRelease`/`OpIsUnique`) standalone owned `OwnedVec[T]`, `OwnedU64Map[V]`, & `OwnedStrMap[V]` with deterministic `Drop()`, cross-region returns, and O(1) zero-copy `Share()` + copy-on-write mutation.
4. **Phase V2-D — First-Class Verification & Effects Showcase (*Complete in v0.61.0*):**
   - Refinement types (`where ...`) and function-level formal contracts (`requires <expr>` / `ensures <expr>`, supporting `result`/`self`/named returns and overflow-safe arithmetic proofs) lowering directly to MIR `RefinFact` + `Opcode.Assume`/`Opcode.Assert` -> `fMIR` `OpAssume`/`OpAssert` + `fverify`/`fsolve`.
   - Full `effect`/`handle`/`resume` lowering to `OpContStart`/`OpContYield`/`OpContResume`.
   - Package-scoped `default handler` declarations for library effects, first-class `Exit` effect, granular `ReadFS`/`WriteFS` sub-effects, and unified `func main() with ...` entry wiring in `_fc_entry`.
   - First-class `linear type` typestate protocol declarations (`linear type Handle { open -> closed }` and payload-carrying `linear type Conn struct { ... } { a -> b -> c }`, `@state` nominal types and receivers, compile-time initial-state/transition/leak/double-use enforcement `E3018`/`E3005`/`E3003` with zero runtime overhead).
   - Ergonomic `gpu func` / `gpu(compute|vertex|fragment[, wg]) func` WebGPU WGSL & Vulkan SPIR-V kernel emission (`--target=wgsl`, `--target=spirv`, `wgslSource`, `spirvBytes`).
5. **Phase V2-E — Pragmatic 0/1-Truncated Homotopy Type Theory (HoTT) over `fMIR` + `fSolve` + `egraph` (*Complete in v0.62.0*):**
   *(Pragmatic systems-grade subset — strictly avoiding full ∞-groupoid/cubical `hcomp` complexity while capturing 95% of HoTT's value automatically via `fsolve` + `egraph` + `fverify`)*
   - **Propositional Truncation (`Prop` / `‖A‖`, -1-types — *Shipped in `std/hott`*):** Formal 0-bit proof erasure (`hott.Prop[T]`, `hott.Path[T]`, `hott.Equiv[A, B]`) and information-flow secrecy (`Secret[T]` non-interference strengthening `finc audit` taint analysis).
   - **Quotient Types (0-truncated HITs: `type Q = T / (~)` — *Shipped + RUP-Verified*):** First-class relational (`T / rel`) and canonical (`T / canon`) quotients with static encapsulation, automatic `finc verify` BMC proof obligations (`canon(canon(x)) == canon(x)`, `rel(x, x)`, `rel(x, y) == rel(y, x)`) discharged via `fsolve/bv` RUP UNSAT proofs, and counterexample detection (`[FMIR-E012]`).
   - **Univalent Zero-Cost Representation Transport (`isoCast[B](x)` — *Shipped*):** Compile-time verified padding-free bit-safe POD value (`A ≃ B`) and zero-copy slice (`[]A ≃ []B`) representation transport with alignment, `const`-preservation, region escape (`E3002`), and quotient-encapsulation enforcement.
   - **Composable Proof Paths (`Id[IR](a, b)`) in `fmir-evidence-v1` (*Shipped in v0.62.0*):** Every verification, optimization (`opt-assert-elide`, `opt-copy-prop`, `opt-fold`, `egraph`, `opt-dce`), BMC (`bv-bmc`), and x86-64 RUP translation validation (`x64-rup-tv`) pass composes by path transitivity `p₁ · p₂ · ... · pₖ : Id[IR](start, end)` with tamper-evident structural IR fingerprinting (`Module.Fingerprint` + `VerifyProofPath`), enforced by the `fverify` domination gate & `finc verify`, and emitted into `fmir-evidence-v1` JSON (`"proof_path"`).
6. **Phase V2-F — Killer App Showcase: Port `alesha-pro/llm.asm` to ZeroGo (`--no-heap` Linux + Bare-Metal `--target=uefi-amd64`):**
   *(Flagship end-to-end demonstration proving ZeroGo + `fMIR` + `fcodegen` can replace raw x86-64 NASM assembly on bare metal with zero GC, zero libc, and zero OS)*
   - **New `uefi-amd64` Target in `fcodegen` + `zerogo`:** Extend the existing `PE32+` Windows x64 emitter (`fcodegen/link/pe_link.fc` + Microsoft x64 ABI) with `EFI_IMAGE_SUBSYSTEM_EFI_APPLICATION` (`Subsystem = 10`), `.reloc` base relocations, zero OS/DLL imports, `efi_main(ImageHandle, *EFI_SYSTEM_TABLE)` entry ABI, UEFI Boot/Console/FileSystem/GOP/MP-Services protocol bindings, and QEMU + OVMF automated boot tests in CI.
   - **x86-64 SIMD Codegen (`AVX2` / `FMA` / `F16C`) in `fcodegen/backend/x64`:** First-class vector ops / auto-vectorized matmul & dequantization kernels (`Q8_0` dot product, `RMSNorm`, `RoPE`, `SwiGLU`, `Softmax`) so pure Go code matches hand-written NASM throughput.
   - **New repository `fincore-lang/zero-llm` (port of `alesha-pro/llm.asm` to Pure ZeroGo):**
     - **Stage 1 (Linux `--no-heap` static ELF64):** Standalone tiny (~20–40 KiB) zero-GC, zero-heap Qwen3-0.6B (`Q8_0`) inference engine with BPE tokenizer, KV cache, `mmap` weight loading, and interactive chat loop.
     - **Stage 2 (Bootable Bare-Metal UEFI `.efi` App via `--target=uefi-amd64`):** Boot straight on QEMU/OVMF and real x86-64 hardware directly from UEFI — load GGUF/weights via UEFI Simple File System or physical memory, multi-core inference via UEFI MP Services / APIC, and direct UEFI console / GOP framebuffer chat UI with zero Linux/Windows kernel.
     - **Stage 3 (Mini-GPT Trainer + Optional GPU/WGSL):** Port the from-scratch forward/backward AdamW trainer and live TUI, plus explore `fincore` `gpu func` / WGSL / Vulkan compute acceleration.

---

## 6. Self-Hosting & Ecosystem Migration Strategy (`finc` + `zerogo` + Shared Crates)

Because `finc` is self-hosted (`finc_seed → finc1 → finc2 == finc3`) and the entire ecosystem (`fmir`, `fsolve`, `fverify`, `fcodegen`, `zerogo`, plus peripheral repos) is written in FinCore, every syntax change must follow a **strict 3-step zero-breakage migration**:

1. **Additive implementation in `finc`:** Land each v2.0 feature (`E1`–`E7`) while keeping the existing v0.52 syntax accepted so `finc1`/`finc2`/`finc3` and all downstream repos continue compiling unchanged.
2. **Topological rewrite across the ecosystem:** After `make bootstrap` (`finc2 == finc3`) and `make update-seed` lock in the new compiler:
   - Rewrite `finc/compiler/` itself first (largest immediate payoff: removing `usize(...)` index casts, `for step < Max` termination boilerplate, manual format buffers, and legacy capability threading).
   - Rewrite the shared compiler stack in topological order: `fmir` → `fsolve` → `fverify` → `fcodegen` → `zerogo` (including migrating `zerogo/main.fc` to `func main() with Stdio, FS, Env, Exit`).
   - Update remaining ecosystem packages (`audio`, `vulkan`, `window`, `pg`, `kafka`, `protobuf`, `streams`, `edit`, `tetris`, etc.).
3. **Legacy pruning (optional v2.0 cut):** Only once `finc`, `zerogo`, and all ecosystem CI pipelines are green on the v2.0 syntax, deprecate and remove redundant legacy forms (such as explicit `main(io Stdio, ...)` capability parameter lists).
