#!/usr/bin/env bash
# Deterministic zero-dependency bundler for FinCore's embedded runtime/*.s and std/*.fc.
# Produces:
#   compiler/bundle/runtime.bin  (keys: "linux_amd64/sys.s", "windows_amd64/sys.s", ...)
#   compiler/bundle/std.bin      (keys: "std/http/http.fc", "std/crypto/tls/tls.fc", ...)
#
# Binary format (little-endian):
#   [4B magic "FCBD"]
#   [u32 count]
#   repeat count times:
#     [u32 pathLen][path bytes]
#     [u32 dataLen][data bytes]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$ROOT_DIR/compiler/bundle"
mkdir -p "$OUT_DIR"

emit_u32_le() {
	local v=$1
	printf "\\x$(printf '%02x' $((v & 255)))\\x$(printf '%02x' $(((v >> 8) & 255)))\\x$(printf '%02x' $(((v >> 16) & 255)))\\x$(printf '%02x' $(((v >> 24) & 255)))"
}

pack_archive() {
	local out_file="$1"
	local base_dir="$2"
	local prefix="$3"
	shift 3
	local files=("$@")
	local tmp="${out_file}.tmp.$$"
	trap 'rm -f "$tmp"' RETURN

	{
		printf 'FCBD'
		emit_u32_le "${#files[@]}"
		local rel key full plen dlen
		for rel in "${files[@]}"; do
			key="${prefix}${rel}"
			full="${base_dir}/${rel}"
			plen=${#key}
			dlen=$(stat -c%s "$full")
			emit_u32_le "$plen"
			printf '%s' "$key"
			emit_u32_le "$dlen"
			cat "$full"
		done
	} > "$tmp"

	if [ -f "$out_file" ] && cmp -s "$tmp" "$out_file"; then
		rm -f "$tmp"
	else
		mv "$tmp" "$out_file"
	fi
}

mapfile -t rt_files < <(cd "$ROOT_DIR/runtime" && find . -type f -name '*.s' | sed 's|^\./||' | LC_ALL=C sort)
mapfile -t std_files < <(cd "$ROOT_DIR/std" && find . -type f \( -name '*.fc' -o -name '*.fci' \) ! -name '*_test.fc' | sed 's|^\./||' | LC_ALL=C sort)

pack_archive "$OUT_DIR/runtime.bin" "$ROOT_DIR/runtime" "" "${rt_files[@]}"
pack_archive "$OUT_DIR/std.bin" "$ROOT_DIR/std" "std/" "${std_files[@]}"
