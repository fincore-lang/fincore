module github.com/fincore-lang/fincore/examples/voice_denoise

finc 0.27.0

target (
	linux . --deny-warnings -o voice_denoise
	win   . --deny-warnings --target=windows_amd64 -o voice_denoise.exe
)
