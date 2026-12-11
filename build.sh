#!/usr/bin/env bash
# Build libextest.so for 64-bit x86-64-v3 (Steam's client is 64-bit) inside the `buildbox` distrobox and print what came out.
#
#   ./build.sh            builds target/dist/libextest.so (stripped)
#
# Where it builds: the `buildbox` distrobox (recipe: ~/Repos/buildbox/create.sh): the bst2 image CI uses with the Freedesktop SDK 26.08.6 toolchain
# (the commit Dakota pins), Rust and LLVM extensions, compiling for x86-64-v3 (RUSTFLAGS="-C target-cpu=x86-64-v3" from the box's login profile).
# Outside the box this script re-runs itself there. A v3 library needs AVX2/BMI2/FMA (any Haswell-or-newer CPU; this machine has them) and is NOT
# byte-comparable with the baseline build the signed image ships.
#
# Our modification to upstream's build: the target is named explicitly. Upstream's .cargo/config.toml (up to 1.0.4) sets
# `target = "i686-unknown-linux-gnu"`, which builds a 32-bit library a 64-bit Steam client cannot preload; upstream commit 18d9d9e (1.0.5)
# removed that default. Passing --target on the command line overrides the config file, so this works on both.
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

# Not in the box yet: run this same script there, as a login shell so /etc/profile.d/buildbox.sh sets PATH, CFLAGS and RUSTFLAGS.
if [[ "${CONTAINER_ID:-}" != buildbox ]]; then
    command -v distrobox > /dev/null || { echo "build.sh: distrobox not found" >&2; exit 1; }
    exec distrobox enter -n buildbox -T -- bash -lc "cd '$PWD' && ./build.sh"
fi

target=x86_64-unknown-linux-gnu
dist=target/dist

# The box must really be set up for v3: a build without the flags would silently be baseline.
[[ "${RUSTFLAGS:-}" == *target-cpu=x86-64-v3* ]] || {
    echo "build.sh: RUSTFLAGS is '${RUSTFLAGS:-}', expected -C target-cpu=x86-64-v3 (run it through a login shell in buildbox)" >&2
    exit 1
}
for t in cargo rustc strip file readelf objdump; do
    command -v "${t}" > /dev/null || { echo "build.sh: ${t} not found" >&2; exit 1; }
done

cargo build --release --locked --target "${target}"

mkdir -p "${dist}"
strip --strip-unneeded -o "${dist}/libextest.so" "target/${target}/release/libextest.so"

# Sanity checks: a 64-bit x86 shared object, no RPATH/RUNPATH.
file "${dist}/libextest.so" | grep -q 'ELF 64-bit LSB shared object, x86-64' || {
    echo "build.sh: ${dist}/libextest.so is not a 64-bit x86 shared object" >&2
    exit 1
}
if readelf -d "${dist}/libextest.so" | grep -qE 'RPATH|RUNPATH'; then
    echo "build.sh: unexpected RPATH/RUNPATH in the library" >&2
    exit 1
fi
# The ELF carries no ISA-level note, so check the code: a v3 build contains VEX-encoded (AVX/AVX2) instructions, a baseline one none.
v3=$(objdump -d "${dist}/libextest.so" | grep -cE '\b(vmovups|vmovdqu|vzeroupper|vpxor|vpcmpeqb|shrx|shlx|andn|bextr)\b' || true)
[[ "${v3}" -gt 0 ]] || {
    echo "build.sh: no AVX2/BMI instructions in the output: this build is not x86-64-v3" >&2
    exit 1
}

echo "built: ${dist}/libextest.so (in $(cat /etc/os-release 2> /dev/null | sed -n 's/^PRETTY_NAME=//p' | tr -d '"') container, $(rustc --version | cut -d' ' -f1-2), $(gcc --version | head -n 1 | cut -d' ' -f3))"
file "${dist}/libextest.so" | sed 's/^[^:]*: /  /'
echo "  x86-64-v3 instructions found: ${v3}"
echo "  highest GLIBC symbol: $(objdump -T "${dist}/libextest.so" | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -n 1)"
echo "  sha256: $(sha256sum "${dist}/libextest.so" | cut -d' ' -f1)"
