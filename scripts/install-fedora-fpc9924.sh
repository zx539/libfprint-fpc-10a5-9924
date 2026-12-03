#!/usr/bin/env bash
set -euo pipefail

libdir=/usr/local/lib64/fpc9924
soname=libfprint-2.so.2
unit=fprintd.service
dropin=/etc/systemd/system/${unit}.d/60-fpc9924.conf

if [[ ${1:-} == --install-built ]]; then
	if [[ $# -ne 2 || $EUID -ne 0 ]]; then
		echo "error: --install-built requires root and the path to a trusted built library" >&2
		exit 2
	fi
	# Install a private library; do not replace Fedora's libfprint or relax fprintd's sandbox.
	install -d -m 0755 "$libdir" "${dropin%/*}"
	install -m 0644 -T "$2" "$libdir/$soname"
	printf '[Service]\nEnvironment=LD_LIBRARY_PATH=%s\n' "$libdir" | install -m 0644 -T /dev/stdin "$dropin"
	restorecon "$libdir" "$libdir/$soname" "${dropin%/*}" "$dropin"
	systemctl daemon-reload
	systemctl restart "$unit"
	exit
fi

if [[ $# -gt 1 || ( $# -eq 1 && $1 != --build-only ) || $EUID -eq 0 ]]; then
	echo "usage (as a regular user): $0 [--build-only]" >&2
	exit 2
fi

script=$(realpath -- "${BASH_SOURCE[0]}")
source_dir="${script%/*}/../libfprint-9924"
source_dir=$(realpath -e -- "$source_dir")
# The old build-fpc9924 can contain absolute paths from a previous checkout location.
build_dir="$source_dir/build-fpc9924-fedora"
if ! grep -Eiq '\.pid[[:space:]]*=[[:space:]]*0x9924([^[:xdigit:]]|$)' "$source_dir/libfprint/drivers/fpcmoc/fpc.c"; then
	echo "error: apply scripts/apply-patch.sh to $source_dir before building" >&2
	exit 1
fi

meson setup "$build_dir" "$source_dir" --reconfigure \
	-Ddrivers=fpcmoc -Dintrospection=false -Ddoc=false -Dinstalled-tests=false
ninja -C "$build_dir"

# Check relocations as well as the selected path before changing the live service.
if ! linkage=$(LC_ALL=C LD_LIBRARY_PATH="$build_dir/libfprint" ldd -r /usr/libexec/fprintd 2>&1) ||
	[[ "$linkage" != *"$soname => $build_dir/libfprint/$soname"* ||
	   "$linkage" == *'not found'* || "$linkage" == *'undefined symbol'* ]]; then
	printf 'error: the patched library cannot be loaded by fprintd:\n%s\n' "$linkage" >&2
	exit 1
fi

library=$(realpath -e -- "$build_dir/libfprint/$soname")
if [[ ${1:-} == --build-only ]]; then
	printf 'Built and checked: %s\n' "$library"
	exit
fi

sudo -- "$script" --install-built "$library"
fprintd-list "$USER"
