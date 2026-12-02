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
	if err := os.WriteFile(filepath.Join(dir, "asset.txt"), []byte("FinCore!"), 0o644); err != nil {
		t.Fatal(err)
	}
	srcPath := filepath.Join(dir, "unified.fc")
	src := `package main with Stdio

const EmbStr = embed("asset.txt")
const EmbRaw = embedBytes("asset.txt")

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

func TestEmbed() i32 {
	s := EmbStr
	b := EmbRaw
	return i32(len(s))*100 + i32(len(b))*10 + i32(s[0]) - 70 + i32(b[7]) - 33
}

func main(out Stdio) {
	var buf [128]byte
	n := formatTo(buf[:], "%d,%d,%d,%d,%d,%d,%d,%d,%d,%d\n",
		i64(TestMatch(0)), i64(TestMatch(2)), i64(TestMatch(5)),
		i64(TestDefer()),
		i64(TestTry(4)), i64(TestTry(-1)),
		i64(TestSelect(0)), i64(TestSelect(7)),
		i64(TestZeroBig()),
		i64(TestEmbed()))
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
	want := "7,121,51,5521,39,-99,42,2007,0,880"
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
    e.TestZeroBig(),
    e.TestEmbed()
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
	bareSrc = bareSrc[:idx] + "func main() {\n\t_ = TestMatch(2) + TestDefer() + TestTry(4) + TestSelect(7) + TestZeroBig() + TestEmbed()\n}\n"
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

// TestCrossTargetComptimeReflect verifies that comptime struct reflection
// (fieldCount/fieldName/fieldTag/fieldOffset/fieldKind/fieldElemKind/fieldLen)
// and runtime struct reflection produce bit-identical results across x86_64 and Wasm32.
func TestCrossTargetComptimeReflect(t *testing.T) {
	root := moduleRoot(t)
	bin := requireFinc0(t)
	if filepath.Base(bin) == "finc0" {
		t.Skip("frozen Stage-0 finc0 is x86_64-only")
	}
	dir := t.TempDir()
	srcPath := filepath.Join(dir, "reflect.fc")
	src := `package main with Stdio

type Vertex struct {
	Pos   [3]f32 "loc:0"
	UV    [2]f32 "loc:1"
	Color u32    "loc:2"
}

type AttrDesc struct {
	Offset   u32
	Kind     u8
	ElemKind u8
	Count    u32
	TagLen   u32
	NameLen  u32
}

comptime func buildVertexAttrs() [3]AttrDesc {
	var v Vertex
	var out [3]AttrDesc
	n := fieldCount(&v)
	for i := usize(0); i < n && i < 3; i++ {
		out[i] = AttrDesc{
			Offset:   u32(fieldOffset(&v, i)),
			Kind:     fieldKind(&v, i),
			ElemKind: fieldElemKind(&v, i),
			Count:    u32(fieldLen(&v, i)),
			TagLen:   u32(len(fieldTag(&v, i))),
			NameLen:  u32(len(fieldName(&v, i))),
		}
	}
	return out
}

const VertexAttrs = buildVertexAttrs()

func TestComptimeReflect() i32 {
	a0 := VertexAttrs[0]
	a1 := VertexAttrs[1]
	a2 := VertexAttrs[2]
	return 300000 + i32(a0.Offset)*10000 + i32(a1.Offset)*100 + i32(a2.Offset) + i32(a0.ElemKind) + i32(a2.Kind)
}

func TestRuntimeReflect(idx usize) i32 {
	var v Vertex
	return i32(fieldCount(&v))*10000 + i32(fieldOffset(&v, idx))*100 +
		i32(fieldKind(&v, idx))*10 + i32(fieldElemKind(&v, idx)) +
		i32(fieldLen(&v, idx)) + i32(len(fieldName(&v, idx))) + i32(len(fieldTag(&v, idx)))
}

func main(out Stdio) {
	var buf [128]byte
	n := formatTo(buf[:], "%d,%d,%d,%d\n",
		i64(TestComptimeReflect()),
		i64(TestRuntimeReflect(0)),
		i64(TestRuntimeReflect(1)),
		i64(TestRuntimeReflect(2)))
	_ = out.WriteStdout(buf[:n])
}
`
	if err := os.WriteFile(srcPath, []byte(src), 0o644); err != nil {
		t.Fatal(err)
	}
	x64Bin := filepath.Join(dir, "reflect_x64")
	if _, stderr, code := runIn(t, root, bin, "build", "-o", x64Bin, srcPath); code != 0 {
		t.Fatalf("x86_64 build failed (exit %d): %s", code, stderr)
	}
	x64Out, err := exec.Command(x64Bin).CombinedOutput()
	if err != nil {
		t.Fatalf("x86_64 run failed: %v\n%s", err, x64Out)
	}
	want := "301238,30191,31389,32094"
	gotX64 := strings.TrimSpace(string(x64Out))
	if gotX64 != want {
		t.Fatalf("x86_64 output = %q, want %q", gotX64, want)
	}
	wasmOut := filepath.Join(dir, "reflect.wasm")
	if _, stderr, code := runIn(t, root, bin, "build", "--target=wasm32", "-o", wasmOut, srcPath); code != 0 {
		t.Fatalf("wasm32 build failed (exit %d): %s", code, stderr)
	}
	if nodeBin, err := exec.LookPath("node"); err == nil {
		js := fmt.Sprintf(`
const fs = require("fs");
WebAssembly.instantiate(fs.readFileSync(%q), { wasi_snapshot_preview1: { fd_write: () => 0 } }).then(({instance}) => {
  const e = instance.exports;
  process.stdout.write([e.TestComptimeReflect(), e.TestRuntimeReflect(0), e.TestRuntimeReflect(1), e.TestRuntimeReflect(2)].join(","));
}).catch(err => { console.error(err); process.exit(1); });
`, wasmOut)
		out, err := exec.Command(nodeBin, "-e", js).CombinedOutput()
		if err != nil {
			t.Fatalf("wasm32 node execution failed: %v\n%s", err, out)
		}
		gotWasm := strings.TrimSpace(string(out))
		if gotWasm != gotX64 {
			t.Fatalf("Wasm32 != x86_64 reflect mismatch: wasm=%q, x86_64=%q", gotWasm, gotX64)
		}
	}
}

// TestGPUShadersVulkan13AndWGSL verifies std/gpu CPU math, SPIR-V 1.3 (validated
// via Khronos spirv-val when installed), and WGSL 1.0 for Mat4, GLSL.std.450 math
// intrinsics, Texture2D+Sampler sampling, and Compute RW/RO StorageBuffers.
func TestGPUShadersVulkan13AndWGSL(t *testing.T) {
	root := moduleRoot(t)
	bin := requireFinc0(t)
	if filepath.Base(bin) == "finc0" {
		t.Skip("frozen Stage-0 finc0 has no GPU shader backend")
	}
	dir := t.TempDir()
	srcPath := filepath.Join(dir, "gpu_test.fc")
	src := `package main with FS, Stdio

import "std/gpu"

type Particle struct {
	Pos gpu.Vec2
	Vel gpu.Vec2
}

type VertOut struct {
	Position gpu.Vec4
	UV       gpu.Vec2
}

type Push3D struct {
	MVP gpu.Mat4
}

shader(vertex) func VS3D(vidx i32, pc Push3D) VertOut {
	p := gpu.Vec4{X: f32(vidx), Y: gpu.Sin(f32(vidx)), Z: f32(0.0), W: f32(1.0)}
	pos := gpu.Mat4MulVec4(pc.MVP, p)
	return VertOut{Position: pos, UV: gpu.Vec2{X: f32(0.5), Y: f32(0.5)}}
}

shader(fragment) func FS3D(in VertOut, tex gpu.Texture2D, samp gpu.Sampler) gpu.Vec4 {
	c := gpu.Sample2D(tex, samp, in.UV)
	s := gpu.Smoothstep(f32(0.0), f32(1.0), gpu.Sqrt(in.UV.X))
	return gpu.Vec4{X: c.X * s, Y: c.Y * s, Z: c.Z * s, W: c.W}
}

shader(compute) func SimCS(gid gpu.UVec3, parts []Particle, dtBuf const []f32) {
	i := gid.X
	if i < u32(len(parts)) {
		dt := dtBuf[0]
		parts[i].Pos.X = parts[i].Pos.X + parts[i].Vel.X*dt + gpu.Cos(f32(i))*f32(0.01)
		parts[i].Pos.Y = parts[i].Pos.Y + parts[i].Vel.Y*dt
	}
}

func main(fs FS, out Stdio) {
	s := gpu.Sin(gpu.HalfPi)
	c := gpu.Cos(f32(0.0))
	sq := gpu.Sqrt(f32(9.0))
	pw := gpu.Pow(f32(2.0), f32(3.0))
	q := gpu.QuatFromAxisAngle(gpu.Vec3{X: f32(0.0), Y: f32(0.0), Z: f32(1.0)}, gpu.HalfPi)
	rv := gpu.QuatRotateVec3(q, gpu.Vec3{X: f32(1.0), Y: f32(0.0), Z: f32(0.0)})
	_ = fs.WriteFile("vs.spv", spirvBytes(VS3D))
	_ = fs.WriteFile("fs.spv", spirvBytes(FS3D))
	_ = fs.WriteFile("cs.spv", spirvBytes(SimCS))
	_ = fs.WriteFile("fs.wgsl", strBytes(wgslSource(FS3D)))
	_ = fs.WriteFile("cs.wgsl", strBytes(wgslSource(SimCS)))
	var buf [128]byte
	n := formatTo(buf[:], "%d,%d,%d,%d,%d\n",
		i64(s*f32(1000.0)), i64(c*f32(1000.0)), i64(sq*f32(1000.0)), i64(pw*f32(1000.0)), i64(rv.Y*f32(1000.0)))
	_ = out.WriteStdout(buf[:n])
}
`
	if err := os.WriteFile(srcPath, []byte(src), 0o644); err != nil {
		t.Fatal(err)
	}
	exe := filepath.Join(dir, "gpu_test")
	if _, stderr, code := runIn(t, root, bin, "build", "-o", exe, srcPath); code != 0 {
		t.Fatalf("gpu_test build failed (exit %d): %s", code, stderr)
	}
	cmd := exec.Command(exe)
	cmd.Dir = dir
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("gpu_test run failed: %v\n%s", err, out)
	}
	if got := strings.TrimSpace(string(out)); got != "1000,1000,3000,8000,1000" {
		t.Fatalf("std/gpu CPU math = %q, want 1000,1000,3000,8000,1000", got)
	}
	fsWgsl, err := os.ReadFile(filepath.Join(dir, "fs.wgsl"))
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"texture_2d<f32>", "sampler", "textureSample(", "smoothstep(", "sqrt("} {
		if !strings.Contains(string(fsWgsl), want) {
			t.Fatalf("fs.wgsl missing %q:\n%s", want, fsWgsl)
		}
	}
	csWgsl, err := os.ReadFile(filepath.Join(dir, "cs.wgsl"))
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"var<storage, read_write>", "var<storage, read>", "arrayLength(&", "cos("} {
		if !strings.Contains(string(csWgsl), want) {
			t.Fatalf("cs.wgsl missing %q:\n%s", want, csWgsl)
		}
	}
	if spirvVal, err := exec.LookPath("spirv-val"); err == nil {
		for _, name := range []string{"vs.spv", "fs.spv", "cs.spv"} {
			vout, verr := exec.Command(spirvVal, "--target-env", "vulkan1.3", filepath.Join(dir, name)).CombinedOutput()
			if verr != nil {
				t.Fatalf("spirv-val failed on %s: %v\n%s", name, verr, vout)
			}
		}
	}

	// Verify float where-refinement catches inverted Smoothstep(0.50, 0.46, x) at compile time (E2013)
	badPath := filepath.Join(dir, "bad_smooth.fc")
	badSrc := "package main\nimport \"std/gpu\"\nfunc main() { _ = gpu.Smoothstep(f32(0.50), f32(0.46), f32(0.48)) }\n"
	if err := os.WriteFile(badPath, []byte(badSrc), 0o644); err != nil {
		t.Fatal(err)
	}
	_, badStderr, badCode := runIn(t, root, bin, "build", "-o", filepath.Join(dir, "bad_smooth"), badPath)
	if badCode == 0 || !strings.Contains(badStderr, "E2013") {
		t.Fatalf("expected E2013 compile-time rejection for inverted gpu.Smoothstep, got code=%d stderr=%s", badCode, badStderr)
	}
}
