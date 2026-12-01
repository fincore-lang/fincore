//go:build unix

package integration

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// TestCrossTargetDifferential compiles the exact same FinCore program using
// enum/match (payload + OR-pattern), defer (LIFO), try (?), select (channel + default),
// and O(1) big-array zero-init across x86_64, Wasm32, ATmega32U4 (AVR), and RP2040 (Thumb),
// executes x86_64 natively and Wasm32 in Node WebAssembly, and verifies identical outputs.
func TestCrossTargetDifferential(t *testing.T) {
	root := moduleRoot(t)
	bin := requireFinc0(t)
	if filepath.Base(bin) == "finc0" {
		t.Skip("frozen Stage-0 finc0 is x86_64-only; cross-target test runs under self-hosted finc")
	}

	dir := t.TempDir()
	srcPath := filepath.Join(dir, "unified.fc")
	src := `package main with Stdio

type Opt enum {
	None
	Some(i32)
}

type MiniChan struct {
	val  i32
	full bool
	open bool
}

func (c *MiniChan) TryRecv() (i32, bool, bool) {
	if c.full {
		v := c.val
		c.full = false
		return v, true, true
	}
	return 0, false, c.open
}

func TestMatch(x i32) i32 {
	var o Opt = Opt.None
	if x > 0 {
		o = Opt.Some(x * 10)
	}
	r := match o {
		Opt.None -> 7
		Opt.Some(v) -> v + 1
	}
	match x {
		1 | 2 -> { return r + 100 }
		_ -> { return r }
	}
	return r
}

func stepDefer(p *i32, d i32) {
	*p = *p*10 + d
}

func runDefer(out *i32) i32 {
	defer stepDefer(out, 1)
	defer stepDefer(out, 2)
	*out = 5
	return *out
}

func TestDefer() i32 {
	var out i32 = 0
	ret := runDefer(&out)
	return ret*1000 + out
}

func mayFail(v i32) (i32, error) {
	if v < 0 {
		return 0, ErrIO
	}
	return v * 3, nil
}

func tryChain(v i32) (i32, error) {
	a := mayFail(v)?
	b := mayFail(a + 1)?
	return b, nil
}

func TestTry(v i32) i32 {
	res, err := tryChain(v)
	if err != nil {
		return -99
	}
	return res
}

func TestSelect(initVal i32) i32 {
	var c1 MiniChan
	c1.open = true
	var c2 MiniChan
	c2.open = true
	if initVal > 0 {
		c2.val = initVal
		c2.full = true
	}
	var out i32 = 0
	select {
	case v, ok := <-c1:
		if ok {
			out = v + 1000
		}
	case v, ok := <-c2:
		if ok {
			out = v + 2000
		}
	default:
		out = 42
	}
	return out
}

func TestZeroBig() i32 {
	var buf [512]byte
	return i32(buf[0]) + i32(buf[255]) + i32(buf[511])
}

func main(out Stdio) {
	var buf [128]byte
	n := formatTo(buf[:], "%d,%d,%d,%d,%d,%d,%d,%d,%d\n",
		i64(TestMatch(0)), i64(TestMatch(2)), i64(TestMatch(5)),
		i64(TestDefer()),
		i64(TestTry(4)), i64(TestTry(-1)),
		i64(TestSelect(0)), i64(TestSelect(7)),
		i64(TestZeroBig()))
	_ = out.WriteStdout(buf[:n])
}
`
	if err := os.WriteFile(srcPath, []byte(src), 0o644); err != nil {
		t.Fatal(err)
	}

	// 1. x86_64 native oracle
	x64Bin := filepath.Join(dir, "unified_x64")
	if _, stderr, code := runIn(t, root, bin, "build", "-o", x64Bin, srcPath); code != 0 {
		t.Fatalf("x86_64 build failed (exit %d): %s", code, stderr)
	}
	x64Out, err := exec.Command(x64Bin).CombinedOutput()
	if err != nil {
		t.Fatalf("x86_64 run failed: %v\n%s", err, x64Out)
	}
	want := "7,121,51,5521,39,-99,42,2007,0"
	gotX64 := strings.TrimSpace(string(x64Out))
	if gotX64 != want {
		t.Fatalf("x86_64 output = %q, want %q", gotX64, want)
	}

	// 2. Wasm32 build + differential execution in Node WebAssembly (when node is present)
	wasmOut := filepath.Join(dir, "unified.wasm")
	if _, stderr, code := runIn(t, root, bin, "build", "--target=wasm32", "-o", wasmOut, srcPath); code != 0 {
		t.Fatalf("wasm32 build failed (exit %d): %s", code, stderr)
	}
	if nodeBin, err := exec.LookPath("node"); err == nil {
		js := fmt.Sprintf(`
const fs = require("fs");
const bytes = fs.readFileSync(%q);
WebAssembly.instantiate(bytes, { wasi_snapshot_preview1: { fd_write: () => 0 } }).then(({instance}) => {
  const e = instance.exports;
  const res = [
    e.TestMatch(0), e.TestMatch(2), e.TestMatch(5),
    e.TestDefer(),
    e.TestTry(4), e.TestTry(-1),
    e.TestSelect(0), e.TestSelect(7),
    e.TestZeroBig()
  ].join(",");
  process.stdout.write(res);
}).catch(err => { console.error(err); process.exit(1); });
`, wasmOut)
		out, err := exec.Command(nodeBin, "-e", js).CombinedOutput()
		if err != nil {
			t.Fatalf("wasm32 node execution failed: %v\n%s", err, out)
		}
		gotWasm := strings.TrimSpace(string(out))
		if gotWasm != gotX64 {
			t.Fatalf("Wasm32 != x86_64 differential mismatch: wasm=%q, x86_64=%q", gotWasm, gotX64)
		}
	}

	// 3. Bare-metal AVR & RP2040 compilation of the same unified language core (without Stdio)
	bareSrcPath := filepath.Join(dir, "unified_bare.fc")
	bareSrc := strings.Replace(src, "package main with Stdio", "package main", 1)
	idx := strings.Index(bareSrc, "func main(out Stdio)")
	bareSrc = bareSrc[:idx] + "func main() {\n\t_ = TestMatch(2) + TestDefer() + TestTry(4) + TestSelect(7) + TestZeroBig()\n}\n"
	if err := os.WriteFile(bareSrcPath, []byte(bareSrc), 0o644); err != nil {
		t.Fatal(err)
	}
	avrOut := filepath.Join(dir, "unified.hex")
	if _, stderr, code := runIn(t, root, bin, "build", "--target=atmega32u4", "-o", avrOut, bareSrcPath); code != 0 {
		t.Fatalf("avr build failed (exit %d): %s", code, stderr)
	}
	rpOut := filepath.Join(dir, "unified.uf2")
	if _, stderr, code := runIn(t, root, bin, "build", "--target=rp2040", "-o", rpOut, bareSrcPath); code != 0 {
		t.Fatalf("rp2040 build failed (exit %d): %s", code, stderr)
	}
}
