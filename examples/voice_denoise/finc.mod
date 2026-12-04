module github.com/fincore-lang/fincore/examples/voice_denoise

finc 0.31.0

require github.com/fincore-lang/audio v0.1.0

target (
	linux . --deny-warnings -o voice_denoise
	win   . --deny-warnings --target=windows_amd64 -o voice_denoise.exe
)
