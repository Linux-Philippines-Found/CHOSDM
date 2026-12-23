#!/usr/bin/env bash

set -Eeuo pipefail

usage() {
  printf 'Usage: %s VERSION ARCH OUTPUT_DIR\n' "$0" >&2
  exit 2
}

[[ $# -eq 3 ]] || usage

version=$1
arch=$2
output_dir=$3

[[ "$version" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || {
  printf 'Invalid version: %s\n' "$version" >&2
  exit 2
}
case "$arch" in
  aarch64|x86_64) ;;
  *)
    printf 'Unsupported package architecture: %s\n' "$arch" >&2
    exit 2 ;;
esac

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT HUP INT TERM

package="$stage/desktopmod"
mkdir -p "$package/bin" "$package/etc" "$package/share"
install -m 0755 "$root/desktopmod/bin/desktopmod" "$package/bin/desktopmod"
install -m 0755 "$root/desktopmod/bin/desktopmod-open" "$package/bin/desktopmod-open"
install -m 0755 "$root/desktopmod/bin/desktopmod-watch" "$package/bin/desktopmod-watch"
install -m 0755 "$root/reverse.sh" "$package/bin/reverse.sh"
install -m 0644 "$root/desktopmod/etc/folders.json" "$package/etc/folders.json"
printf '%s\n' "$version" >"$package/share/VERSION"
printf '%s\n' "$arch" >"$package/share/ARCH"
chmod 0755 "$package" "$package/bin" "$package/etc" "$package/share"
chmod 0644 "$package/share/VERSION" "$package/share/ARCH"

mkdir -p "$output_dir"
output="$output_dir/chosdm-$version-$arch.tar.gz"
tar --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner \
  -cf - -C "$stage" desktopmod | gzip -n >"$output"
printf 'Packaged %s\n' "$output"
