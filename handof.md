# FinCore Next-Session Handoff (`v0.10.0` -> `v0.11.0`)

## Current Verified Baseline (`v0.10.0`)

- **3-stage self-hosting fixed point:** `make bootstrap` verified bit-for-bit (`stage2.s == stage3.s`, `finc2 == finc3`, `testdata/integration` all green, `make test-examples` green, `testdata/v07` 72/72 green, `std/{net,lens,attention,sim}` & `examples/living_studio` all green).
- **Zero external toolchain (including `finc build -g`):** Native in-memory x86-64 assembler (`x64_asm.fc`), ELF64 static/dynamic linker (`elf_link.fc`) with native DWARF v4 `.debug_line` + section headers, and pure `SYS_getdents64` directory listing (`_fc_rt_fs_list_entries` in `runtime/linux_amd64/sys.s`). Only `run_cmd.fc`, `test_cmd.fc`, `get_cmd.fc`, and `main.fc` hold `Exec`.
- **97.2% Layer-2 Total Compiler:** `1,164 / 1,198` functions+methods are provably terminating Layer-2 total (`34` `Div` remaining: server loops, `Exec.Run`, serial I/O, externs); `4,814` call edges; `1,959` bounds checks proven.
- **Orthogonal Effect / Capability / Resource System:**
  - `Div` = potential non-termination only; `Unsafe` = raw memory/syscalls/FFI; OS Capabilities = scoped values (`Syscall`, `FS`, `Net`, `Exec`, `Stdio`, `Clock`, `Env`, `Signals`).
  - User-defined `scoped type` + root `Syscall` (`Syscall.Raw6`) powering pure-FinCore `std/os` (0 `Div`) and `std/net` (including non-blocking `TryAccept`/`TryRead`/`TryWrite` with 0 `Div`).
  - Compile-time invariants enforced directly by `finc`:
    - `E2006`: package import cycles forbidden.
    - `E2016`: unused private (lowercase) top-level functions forbidden.
    - `E3014`: all `NewArena`/`NewScope`/`NewFiberScope`/`NewParScope` capacities statically bounded.
    - `E4002` / `E4004`: $O(V+E)$ Kosaraju SCC totality prover on $G \setminus D$ + real integer type-checking of `decreases(expr)`.
    - `E5001` / `E3011`: orthogonal `Div` vs `Unsafe` enforcement (total `main` allowed).
    - `E5004`: language-level package capability ceilings (`package foo pure` / `package foo with ...`).
    - `E5005`: unnecessary `with Div` and unused OS capability parameters rejected.
- **FinCore Living Studio (`finc studio --port=7700 ./compiler`):** 5 lenses including `5: Relational Insights (Datalog)` with live least-fixed-point queries (`dead(F)`, `file_cycle(A,B)`, `div_root(F)`, `reaches_cap(F,"Exec")`, `hub(F,N)`, `pure_candidate(File)`), shortest capability witness paths, and blast-radius hubs.

> **Important Bootstrap Seed Note:**
> `bootstrap/seed/finc_seed.s.gz` is still at `v0.9.0` (does not yet know `package ... pure`, `scoped type`, `Syscall`, `E5005`, `E2016`, etc.).
> Before using `package ... pure` ceilings or new language features inside `./compiler/` itself, run `make update-seed` (after verifying a clean `make bootstrap` fixed point) so `bootstrap/seed/finc_seed.s.gz` is promoted to `v0.10.0`. Never touch frozen Go Stage-0 code in `bootstrap/`.

---

## Next Mission (2 Core Objectives)

We want to do **BOTH**:

### Objective 1: Go-Style Cross-Package Export Visibility (`E2017`)

FinCore already has Go-style packages (`1 dir = 1 package`, `import`, `finc.mod`, `E2006` import-cycle rejection, and `E2016` private dead-function detection), but does **not yet enforce cross-package export visibility**.

#### Specification
- **Export rule (identical to Go):**
  - Identifiers starting with uppercase ASCII `A..Z` are **exported** (visible from other packages).
  - Identifiers starting with lowercase ASCII `a..z` (or `_`) are **package-private** (visible only inside the declaring package, including `*_test.fc` files in that same package).
- **New diagnostic code (`compiler/pool.fc`):**
  - `E2017 u16 = 2017 // UNEXPORTED_SYMBOL`
- **Where to enforce (`compiler/check.fc` & `compiler/resolve.fc`):**
  1. **Package-qualified symbol access (`pkg.sym` in `NKSelector` / `checkSelector` / `checkCall` / `resolveTypeNode`):**
     - If `targetPkg != curPkg` and `sym` (function, const, var, type, effect) starts with lowercase `a..z` -> emit `E2017: cannot reference unexported symbol from another package`.
  2. **Struct fields (`x.field` in `checkSelector` and `T{field: val}` in `checkStructLit`):**
     - If the struct's declaring `pkgID != c.pkgID` and `field` starts with lowercase `a..z` -> emit `E2017: cannot access unexported struct field from another package`.
  3. **Methods (`x.method(...)` in `checkMethodCall`):**
     - If the method's declaring `pkgID != c.pkgID` and `method` starts with lowercase `a..z` -> emit `E2017: cannot call unexported method from another package`.
     - *(Exception: compiler-invoked lifecycle hooks like `Drop` are already capitalized.)*
  4. **Type references (`pkg.myType`, `resolveTypeNode`):**
     - Reject referencing unexported types/effects across package boundaries (`E2017`).
- **Audit & Conformance Tests:**
  - Audit all `std/*`, `examples/*`, and `testdata/*` packages to make sure any intentionally cross-package symbol/field/method is capitalized (or fix accidental private accesses).
  - Add permanent fail tests in `testdata/v07/fail/` (e.g. `fail_v07_unexported_func.fc`, `fail_v07_unexported_field.fc`, `fail_v07_unexported_method.fc`) + a pass test verifying same-package private access works.

---

### Objective 2: Modularize `./compiler/` into Clean, Acyclic Packages

Currently all 49 files of `./compiler/` live in a single monolithic `package main` with shared static arrays, which prevents `E2006` (import-cycle rejection) and `E5004` (`package ... pure` ceilings) from guarding the compiler's own internal architecture. Live Datalog analysis (`file_cycle(A, B)`) currently reports one 25-file internal SCC held together by 4 specific coupling seams.

#### Step 2.0: Promote Bootstrap Seed (Prerequisite)
- Run `make update-seed` once Objective 1 passes `make bootstrap`, so `finc_seed` supports `package ... pure`, `E2017`, and multi-package compiler builds seamlessly.

#### Step 2.1: Sever the 4 Architectural Coupling Seams First
Before splitting directories, cut the 4 exact reverse edges identified by `finc studio` Lens 5:
1. **`check.fc -> graph.fc` (2 calls):** Move `graphCapParamName` and `graphEffectName` into `types.fc`.
2. **`resolve.fc -> lsp.fc` (1 call):** Invert LSP's in-memory file overlay hook so `resolve.fc` reads from a neutral overlay buffer in `pool.fc` instead of calling into `lsp.fc`.
3. **`build.fc <-> hot.fc` (4 vs 4 calls):** Split `cmdWatch` out of `hot.fc` into `watch_cmd.fc` so `build.fc -> hot.fc` is strictly one-way (and `watch_cmd.fc -> build.fc` sits strictly above both).
4. **`asm_buf.fc / codegen_thumb.fc <-> mem.fc` (1-4 calls):** Split stack-frame recording state (`memRecordFuncFrame` data arrays) from the `cmdMem` / `analyzeProgramMemory` driver so codegen never calls into CLI/analysis orchestration.

#### Step 2.2: Create `compiler/finc.mod` and Target Package DAG
Introduce `compiler/finc.mod` (`module finc`) and split `./compiler/` into strictly acyclic subpackages with explicit `E5004` capability ceilings:

```text
compiler/
├── finc.mod                  # module finc
├── main.fc                   # thin CLI dispatcher (package main)
├── pool/                     # package pool pure         (arenas, string interner, diags, overlay)
├── syntax/                   # package syntax pure       (lexer, ast, parser)
├── types/                    # package types pure        (type system, layout, effects, caps)
├── sema/                     # package sema with FS, Env (resolve, comptime, prove, check, mod, embed)
├── analysis/                 # package analysis pure     (graph, datalog export, WCSE mem report)
├── codegen/                  # package codegen pure      (asm_buf, x64_mir, x64_par, x64_asm, elf_link,
│                             #                            pe_link, wasm, wgsl, spirv, thumb, avr, web_bundle)
└── cmd/                      # CLI subcommands with minimal per-package capability ceilings:
    ├── build/                #   0 Exec! (build + hot-reload emission)
    ├── check/                #   0 Div, 0 Exec
    ├── parse/                #   0 Div, 0 Exec
    ├── fmt/                  #   0 Div, 0 Exec
    ├── init/                 #   0 Div, 0 Exec
    ├── graph/                #   0 Div, 0 Exec
    ├── mem/                  #   0 Div, 0 Exec
    ├── studio/               #   Net, Clock, Signals, FS, Stdio (0 Exec)
    ├── lsp/                  #   Stdio, Env, FS (0 Exec)
    ├── watch/                #   FS, Clock, Env, Stdio (0 Exec)
    ├── flash/                #   FS, Clock, Env, Stdio, Unsafe (0 Exec)
    ├── run/                  #   Exec
    ├── test/                 #   Exec
    └── get/                  #   Exec
```

*(Note: verify `resolve.fc`'s `MaxPkgs` and `loadPkg` `names [64]string` limits — both are already well above ~20 packages; check `resolveModuleImport` handles subpackages of root `finc.mod` like `import "finc/pool"` cleanly!)*

#### Step 2.3: Export Minimal Public APIs Between Compiler Packages
- Keep internal helpers lowercase (`E2017` enforced!) and export only the clean cross-package API surface (uppercase).
- Keep all pure packages sealed with `package <name> pure` (`E5004` enforced at compile time!).

#### Step 2.4: Verification Checklist
1. `make bootstrap` passes bit-for-bit (`stage2.s == stage3.s`, `finc2 == finc3`, `testdata/integration` all green).
2. `make test-examples` and all `std/*` + `examples/living_studio` unit tests pass.
3. `finc check --json ./compiler` reports **0 errors**, **~97%+ Layer-2 Total**, and all pure compiler packages sealed with `package ... pure`.
4. `finc studio --port=7700 ./compiler` in `Group: By Package` mode shows a clean layered DAG with **0 cross-package cycles** and **`Exec` isolated strictly to `cmd/run`, `cmd/test`, `cmd/get`**.
5. Update `bootstrap/seed/finc_seed.s.gz` via `make update-seed` if needed and re-verify `make bootstrap` from the updated seed.
