package integration

import (
	"os/exec"
	"strings"
	"testing"
)

// TestBoundsCheckedIndex: an index that the compiler cannot prove in range
// must stop the program before it reads or writes outside the array or slice.
func TestBoundsCheckedIndex(t *testing.T) {
	for _, src := range []string{"testdata/integration/bounds_array.fc", "testdata/integration/bounds_slice.fc"} {
		t.Run(src, func(t *testing.T) {
			bin := buildFC(t, src, buildMode{name: "native"})
			out, err := exec.Command(bin).CombinedOutput()
			if err == nil {
				t.Fatalf("%s: out-of-range index did not stop the program:\n%s", src, out)
			}
			if strings.Contains(string(out), "unreachable") {
				t.Fatalf("%s: program continued after an out-of-range index:\n%s", src, out)
			}
		})
	}
}

// TestWideStruct: a struct with more than 128 fields keeps every field.
func TestWideStruct(t *testing.T) {
	bin := buildFC(t, "testdata/integration/wide_struct.fc", buildMode{name: "native"})
	out, err := exec.Command(bin).CombinedOutput()
	if err != nil {
		t.Fatalf("wide_struct failed: %v\n%s", err, out)
	}
	if got := strings.TrimSpace(string(out)); got != "wide 1 128 139" {
		t.Fatalf("wide_struct output = %q, want %q", got, "wide 1 128 139")
	}
}
