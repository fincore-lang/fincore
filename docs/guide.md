# FinCore v0.49 Language & Standard Library Guide

FinCore compiles directly to **standalone static Linux x86_64 ELF64 machine code** — **zero `libc`, zero garbage collector, zero runtime VM**.

## 1. CLI Commands

```sh
finc version                            # Print compiler version
finc init <module>                      # Create a finc.mod manifest in current directory
finc build -o app main.fc               # Compile to standalone static ELF64
finc build --emit-asm=app.s -o app ...  # Also save generated x86_64 GAS assembly
finc run main.fc                        # Build & run immediately
finc check [--pretty] main.fc           # Type, scope, totality, and where-clause check
finc fmt [-w | --check] file.fc         # Canonical tab-indented source formatter
finc test [-v] testdata/                # Run conformance suite
```

### Module Manifest (`finc.mod`)
FinCore discovers `finc.mod` upward from the target package directory (like `go.mod`):
```text
module myapp

finc 0.13.0

require (
	shared ../shared
	extlib ./vendor/extlib
)

replace oldmod => ./vendor/newmod
```
Imports under `myapp/...` resolve relative to the `finc.mod` root, and `require`/`replace` map prefixes to local or vendored directories with zero network access during builds.

## 2. Core Language Features

### Two-Tier Totality + Comptime (Zero `unsafe`)
- **Layer 1 (`comptime func`):** fuel-bounded compile-time evaluation and `Code n` / `El(...)` intensional type constructors.
- **Layer 2 (`func`, default):** provably terminating total functions (counting loops T1, slice-shrink loops T2, structural/measured recursion `decreases(...)`).
- **Guarded Productivity (`with Guarded`):** explicit coinductive/event-loop boundary (`E4006`) where every non-total loop and recursive cycle must cross a productive step (I/O, `Clock.Sleep`, `FiberPark`/`FiberYield`, blocking `select`, or algebraic effect op).
- **Scoped OS & Hardware Capabilities:** `Syscall`, `FS`, `Net`, `Exec`, `Stdio`, `Clock`, `Env`, `Signals`, `Mem`, `MMIO`, plus `opaque type` encapsulation and package-level ceilings (`package foo pure` / `package foo with ...`).

### Sum Types & Exhaustive Pattern Matching
```go
type Result[T any] enum {
	Ok(T)
	Err(error)
}

func unwrapOr(r Result[u32], fallback u32) u32 {
	return match r {
		Ok(v) -> v
		Err(_) -> fallback
	}
}
```

### Algebraic Effects & Linear One-Shot Continuations
```go
effect Yield[T any] { yield(v T) }

func scanLines(data []byte) with Yield[[]byte] { ... }

func count(data []byte) usize {
	n := usize(0)
	handle scanLines(data) {
		yield(_) -> { n++; resume() }
	}
	return n
}
```

### Dependent Dimensions, `where` Proofs & Zero-Check Indexing
```go
func concat[m usize, n usize, T any](a [m]T, b [n]T) [m + n]T { ... }

// Emits ZERO runtime bounds checks!
func at[n usize, T any](a *[n]T, i usize where i < n) T {
	return a[i]
}
```

### Immutable Views, Compile-Time `embed`, Bounded `Arena`, `f32`/`f64`, `Atomic[T]`, Generic Constraints
- `const []T`, `const *T`, zero-alloc `string` ↔ `const []byte` newtype conversions (`const []byte(s)`, `string(b)`)
- Compile-time file embedding directly into `.rodata` (FinCore's equivalent of Go `//go:embed`, zero heap, zero syscalls, relative paths only — `..` and `/...` rejected at compile time):
  ```go
  const indexHTML = embed("assets/index.html")       // string (works in comptime len/index & const structs)
  const favicon   = embedBytes("assets/favicon.ico") // const []byte (zero-copy .rodata view)
  ```
- `scope a := NewArena(65536) { buf, err := a.AllocBytes(256); ... }` (O(1) bump + O(1) `munmap`)
- Hardware SSE2 `f32`/`f64` + `%f` formatting
- Lock-free `Atomic[T]` (`Load`, `Store`, `Add`, `Swap`, `CompareAndSwap`)
- Shallow static constraints: `Equal`, `Ordered`, `Numeric` (0 vtables, 100% monomorphized)

### M:N `epoll` Fiber Concurrency (`NewFiberScope`)
```go
scope conns := NewFiberScope(4, 4096) {
	for {
		if err := conns.Ready(drainCtx); err != nil { break }
		conn, err := ln.Accept(drainCtx)
		if err != nil { continue }
		_ = conns.Spawn(drainCtx, func() with Guarded { handleConn(conn) })
	}
}
```

### Typed Kernel Syscalls (`extern "syscall:NR"`) & Scoped C FFI (`with FFI`)
Programs without C `extern` or `link` compile to 100% static zero-libc ELF64 binaries. Linux kernel syscalls are declared with typed pointers/slices, linear `FD` handles, and dependent `where` contracts (gated by `Syscall`, zero `unsafe`):
```go
extern "syscall:0" func sysRead(sys Syscall, fd const *FD, buf []byte) (n i64 where n <= i64(len(buf)))
extern "syscall:3" func sysClose(sys Syscall, fd FD) i64
```
To call external C/GPU/Win32 libraries (e.g. Vulkan, X11, WinMM), declare `link <lib>` in `finc.mod` (or `-l<lib>` on `finc build`) and gate declarations with `with FFI` (`E3011`):
```go
extern func vkCreateInstance(info const *VkInstanceCreateInfo, alloc u64, out *u64) i32 with FFI
extern "read" func cRead(fd i32, ev *jsEvent, count usize where count == 8) i64 with FFI
```
Slices (`[]T`, `const []T`) flatten atomically to `(ptr, len)` ABI registers; for C structs embedding raw pointers, `cstr(s string) u64`, `ffiPtr(p *T) u64`, and `ffiSlicePtr(s []T) u64` are available inside `with FFI` functions.

## 3. Standard Library (`std/`)

| Package | Purpose |
| :--- | :--- |
| `std/vec` | Bounded `Vec[N, T]` and `ListArena` |
| `std/maps` | Bounded open-addressed hash tables |
| `std/bytes` | Mutable/immutable byte-slice utilities |
| `std/strings` | Zero-copy `const []byte` / `string` helpers (`Cut`, `TrimSpace`, `EqualFold`, `SplitByte`) |
| `std/strconv` | Allocation-free integer formatting & parsing |
| `std/sort` | Total in-place sorting |
| `std/path` | Zero-allocation path manipulation |
| `std/json` | Bounded `json.Builder[N]` encoder + zero-copy `GetString`/`GetInt`/`GetUint`/`GetBool` |
| `std/http` | Zero-GC M:N `epoll` HTTP/1.1 Keep-Alive server (`http.Server`), `Router` (`:params`, `*wildcard`, `QueryValue`, `CookieValue`), live SSE (`ServeStream`, `SSEStream`), and client (`Get`, `Post`, `Do`, `SubscribeSSE`) |
| `std/net/dns` | Pure-FinCore RFC 1035 DNS A-record resolver (`/etc/hosts`, `/etc/resolv.conf`, `QueryUDP`, `QueryTCP`, `ResolveIPv4`) |
| `std/time` | Zero-GC UTC calendar (`Clock.UnixNs()`, `DateTime`, RFC 3339 format/parse, RFC 7231 HTTP-date) |
| `std/flag` | Go-style zero-GC CLI flag parser over `Env` (`Bool`, `Uint`, `Int`, `String`, `--`, positional args, `WriteUsage`) |
| `std/rand` | Layer-2 total PRNG (`Xorshift64*`, `Intn`, Fisher-Yates `Shuffle`) |
| `std/sql` | Driver-agnostic zero-GC SQL core (`Param` enum, zero-copy `Row`, `RowBuf`, `Result`, `DBError` SQLSTATE; pair with [`github.com/fincore-lang/pg`](https://github.com/fincore-lang/pg)) |
| `std/encoding/hex` | Zero-alloc hexadecimal `Encode` / `Decode` (`EncodedLen`, `DecodedLen`) |
| `std/encoding/base64` | Zero-alloc RFC 4648 base64 `Encode` / `Decode` (`EncodedLen`, `DecodedLen`) |
| `std/crypto/sha256` | Layer-2 total FIPS 180-4 SHA-256 (`Sum256` one-shot + streaming `Hasher`) |
| `std/log` | Zero-alloc structured logger over `Stdio` + `Clock` (`Debug`/`Info`/`Warn`/`Error`/`InfoKV`/`ErrorKV`) |
| `std/chan` | Bounded zero-GC MPMC CSP channels (`Chan[N, T]`: `Send`, `Recv`, `TrySend`, `TryRecv`, `Close` over `NewFiberScope`) |
| `std/sync` | ZIO-inspired concurrency & resilience (`Semaphore.WithPermit`, `CircuitBreaker`, `TokenBucket` rate limiter) |
| `std/retry` | ZIO-inspired composable retry `Schedule` (`Fixed`, `Exponential`, `Fibonacci`, `WithJitter`, `Do`, `DoIf`) |
| `std/datalog` | Finitist stratified & Flix-style Lattice Datalog (`Unary`, `Binary`, `Join`, `TransitiveClosure`, `AntiJoin`, `LatticeMap`, `ShortestPaths`, `PropagateBits`) |
