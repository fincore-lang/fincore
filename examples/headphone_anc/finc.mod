module github.com/fincore-lang/fincore/examples/headphone_anc

finc 0.31.0

require github.com/fincore-lang/audio v0.1.0

target (
	linux . --deny-warnings -o headphone_anc
	win   . --deny-warnings --target=windows_amd64 -o headphone_anc.exe
)
