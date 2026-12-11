#!/usr/bin/env bash
# Install the library built by build.sh under /usr/local (which on an Atomic/bootc system is
# /var/usrlocal, persistent across image upgrades).
#
#   ./install.sh [--lib FILE] [--prefix DIR] [--dry-run]
#   ./install.sh --verify [--prefix DIR]     sha256sum -c SHA256SUMS (no sudo): the check after an upgrade
#   ./install.sh --remove [--prefix DIR]
#
# Files (the layout the Dakota image used, so LD_PRELOAD=<dir>/lib64/libextest.so or
# <dir>/$LIB/libextest.so both work):
#   <prefix>/lib/extest/lib64/libextest.so
#   <prefix>/lib/extest/lib/x86_64-linux-gnu/libextest.so   (the same file)
#   <prefix>/lib/extest/LICENSE
#   <prefix>/lib/extest/SHA256SUMS
#
# One sudo call (one security-key touch) for the whole install. SUDO= (empty) means no sudo.
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

lib=target/dist/libextest.so
prefix=/usr/local
mode=install
dry=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --lib) lib="${2:?--lib needs a file}"; shift 2 ;;
        --prefix) prefix="${2:?--prefix needs a directory}"; shift 2 ;;
        --dry-run) dry=1; shift ;;
        --verify) mode=verify; shift ;;
        --remove) mode=remove; shift ;;
        -h | --help) sed -n '2,16p' "$0"; exit 0 ;;
        *) echo "install.sh: unknown argument $1" >&2; exit 2 ;;
    esac
done

# The prefix: absolute, not /, no whitespace, no "..".
[[ "${prefix}" == /* && "${prefix}" != / && ! "${prefix}" =~ [[:space:]] && "/${prefix}/" != *"/../"* ]] || {
    echo "install.sh: bad --prefix: ${prefix}" >&2
    exit 1
}
prefix="${prefix%/}"
dest="${prefix}/lib/extest"

run_priv() {
    # SUDO defaults to sudo; empty or root means no sudo.
    local s="${SUDO-sudo}"
    if [[ "${EUID}" -eq 0 || -z "${s}" ]]; then "$@"; else "${s}" "$@"; fi
}

case "${mode}" in
    verify)
        [[ -d "${dest}" ]] || { echo "install.sh: ${dest} does not exist" >&2; exit 1; }
        (cd "${dest}" && sha256sum -c SHA256SUMS)
        ;;
    remove)
        [[ ! -L "${dest}" ]] || { echo "install.sh: ${dest} is a symlink, refusing" >&2; exit 1; }
        echo "remove ${dest}"
        [[ "${dry}" -eq 1 ]] || run_priv rm -rf --one-file-system -- "${dest}"
        ;;
    install)
        [[ -f "${lib}" ]] || { echo "install.sh: ${lib} not found; run ./build.sh first (or pass --lib FILE)" >&2; exit 1; }
        file "${lib}" | grep -q 'ELF 64-bit LSB shared object, x86-64' || {
            echo "install.sh: ${lib} is not a 64-bit x86 shared object" >&2
            exit 1
        }
        [[ ! -L "${prefix}/lib" && ! -L "${dest}" ]] || { echo "install.sh: refusing a symlinked ${prefix}/lib or ${dest}" >&2; exit 1; }
        echo "install ${lib} (sha256 $(sha256sum "${lib}" | cut -c1-12)) -> ${dest}/{lib64,lib/x86_64-linux-gnu}/libextest.so"
        [[ "${dry}" -eq 1 ]] && exit 0
        lib=$(readlink -f "${lib}")
        license=$(readlink -f LICENSE)
        run_priv bash -c '
            set -euo pipefail
            lib=$1; license=$2; dest=$3
            install -Dm0755 "$lib" "$dest/lib64/libextest.so"
            install -Dm0755 "$lib" "$dest/lib/x86_64-linux-gnu/libextest.so"
            install -Dm0644 "$license" "$dest/LICENSE"
            (cd "$dest" && sha256sum lib64/libextest.so lib/x86_64-linux-gnu/libextest.so LICENSE > SHA256SUMS)
            cat "$dest/SHA256SUMS"
        ' _ "${lib}" "${license}" "${dest}"
        ;;
esac
