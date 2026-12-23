#!/usr/bin/env bash

set -Eeuo pipefail

readonly REPOSITORY_URL="https://github.com/Linux-Philippines-Found/CHOSDM"
readonly PREFIX_DEFAULT="/usr/local/desktopmod"
readonly MANIFEST_REL=".chosdm/ownership.tsv"

PREFIX=${DESKTOPMOD_PREFIX:-$PREFIX_DEFAULT}
VERSION=""
DRY_RUN=0
TESTING=${DESKTOPMOD_TESTING:-0}
STAGE=""
CONFIG_TMP=""
MANIFEST_PATH=""
MANIFEST_EXISTED=0
MANIFEST_CHANGED=0
RELEASE_CREATED=0
CURRENT_CHANGED=0
COMMITTED=0
OLD_CURRENT=""
NEW_RELEASE=""
CURRENT_STEP="startup"
declare -a CREATED_LINKS=()
declare -A RELEASE_HASHES=()
declare -A OWNED_LINKS=()
declare -A OWNED_RELEASE_FILES=()
declare -A WRAPPER_TARGETS=(
  ["bin/desktopmod"]="../current/bin/desktopmod"
  ["bin/desktopmod-open"]="../current/bin/desktopmod-open"
  ["bin/desktopmod-watch"]="../current/bin/desktopmod-watch"
  ["bin/reverse.sh"]="../current/bin/reverse.sh"
)

usage() {
  cat <<'EOF'
Usage: bash install.sh [--version TAG] [--prefix PATH] [--dry-run]

Downloads and verifies a versioned CHOSDM user-space release. By default the
latest stable GitHub release is selected. Configuration and logs are retained
when upgrading or uninstalling. This installer does not add native Ash icons.
EOF
}

banner() {
  printf '========================================\n'
  printf '  CHOSDM Installer\n'
  printf '  ChromeOS user-space release setup\n'
  printf '========================================\n'
}

fail() {
  printf 'CHOSDM installer: ERROR: Step failed - %s: %s\n' "$CURRENT_STEP" "$*" >&2
  printf 'CHOSDM installer: ERROR: Check terminal output and $PREFIX/logs for launcher logs, then retry or report the failure.\n' >&2
  exit 1
}

step() {
  CURRENT_STEP=$1
  printf 'CHOSDM installer: [%s] %s\n' "$CURRENT_STEP" "$2"
}

info() {
  printf 'CHOSDM installer: %s\n' "$*"
}

valid_version() {
  [[ "$1" =~ ^v[0-9]+(\.[0-9]+){2}([+-][A-Za-z0-9.-]+)?$ ]]
}

cleanup_release() {
  local release_dir=$1
  local file directory entry
  local -a entries=()
  [[ -d "$release_dir" && ! -L "$release_dir" ]] || return 0
  for directory in bin etc share; do
    if [[ -L "$release_dir/$directory" ]]; then
      printf 'CHOSDM installer: preserving symlink in release directory: %s\n' \
        "$release_dir/$directory" >&2
      return 1
    fi
  done
  for file in \
    bin/desktopmod \
    bin/desktopmod-open \
    bin/desktopmod-watch \
    bin/reverse.sh etc/folders.json share/VERSION share/ARCH; do
    if [[ -e "$release_dir/$file" || -L "$release_dir/$file" ]]; then
      if [[ -d "$release_dir/$file" && ! -L "$release_dir/$file" ]]; then
        printf 'CHOSDM installer: preserving unexpected directory: %s\n' \
          "$release_dir/$file" >&2
        return 1
      fi
      rm -f -- "$release_dir/$file"
    fi
  done
  for directory in bin etc share; do
    if [[ -d "$release_dir/$directory" ]]; then
      rmdir "$release_dir/$directory" 2>/dev/null || {
        printf 'CHOSDM installer: preserving unrecognized files in %s\n' \
          "$release_dir/$directory" >&2
        return 1
      }
    fi
  done
  shopt -s nullglob dotglob
  entries=("$release_dir"/*)
  shopt -u nullglob dotglob
  for entry in "${entries[@]}"; do
    [[ "${entry##*/}" == .chosdm-release ]] || {
      printf 'CHOSDM installer: preserving unrecognized file in %s\n' "$release_dir" >&2
      return 1
    }
  done
  if [[ -e "$release_dir/.chosdm-release" || -L "$release_dir/.chosdm-release" ]]; then
    [[ -f "$release_dir/.chosdm-release" && ! -L "$release_dir/.chosdm-release" ]] || return 1
    rm -f -- "$release_dir/.chosdm-release"
  fi
  rmdir "$release_dir" 2>/dev/null || {
    printf 'CHOSDM installer: preserving unrecognized files in %s\n' "$release_dir" >&2
    return 1
  }
}

cleanup_stage() {
  local stage_dir=$1
  local file
  [[ -d "$stage_dir" && ! -L "$stage_dir" ]] || return 0
  [[ -f "$stage_dir/.chosdm-stage" && ! -L "$stage_dir/.chosdm-stage" ]] || return 0
  [[ $(cat "$stage_dir/.chosdm-stage") == "CHOSDM staging v1" ]] || return 1
  for file in archive.tar.gz SHA256SUMS archive.list archive.verbose ownership.before ownership.was-absent; do
    [[ ! -d "$stage_dir/$file" ]] && rm -f -- "$stage_dir/$file"
  done
  if [[ -d "$stage_dir/desktopmod" && ! -L "$stage_dir/desktopmod" ]]; then
    cleanup_release "$stage_dir/desktopmod" || return 1
  fi
  rm -f -- "$stage_dir/.chosdm-stage"
  rmdir "$stage_dir" 2>/dev/null
}

rollback_on_exit() {
  local result=$?
  trap - EXIT HUP INT TERM
  if (( result != 0 && COMMITTED == 0 )); then
    info "Installation did not complete; restoring the previous active release."
    local link
    if (( CURRENT_CHANGED )); then
      if [[ -n "$OLD_CURRENT" ]]; then
        local restore_link="$PREFIX/.current-restore.$$"
        if ln -s -- "$OLD_CURRENT" "$restore_link"; then
          mv -fT -- "$restore_link" "$PREFIX/current" || true
        fi
      elif [[ -L "$PREFIX/current" ]]; then
        rm -f -- "$PREFIX/current"
      fi
    fi
    for link in "${CREATED_LINKS[@]}"; do
      if [[ -L "$PREFIX/$link" ]]; then
        rm -f -- "$PREFIX/$link"
      fi
    done
    if (( MANIFEST_CHANGED )); then
      if (( MANIFEST_EXISTED )) && [[ -f "$STAGE/ownership.before" ]]; then
        cp -p -- "$STAGE/ownership.before" "$MANIFEST_PATH.rollback"
        mv -f -- "$MANIFEST_PATH.rollback" "$MANIFEST_PATH"
      else
        rm -f -- "$MANIFEST_PATH"
      fi
    fi
    if (( RELEASE_CREATED )) && [[ -n "$NEW_RELEASE" ]]; then
      cleanup_release "$NEW_RELEASE" || true
    fi
  fi
  if [[ -n "$STAGE" ]]; then
    cleanup_stage "$STAGE" || true
  fi
  if [[ -n "$CONFIG_TMP" && -f "$CONFIG_TMP" && ! -L "$CONFIG_TMP" ]]; then
    rm -f -- "$CONFIG_TMP"
  fi
  exit "$result"
}

trap rollback_on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

normalize_prefix() {
  [[ "$PREFIX" == /* ]] || fail "Installation prefix must be an absolute path: $PREFIX"
  [[ "$PREFIX" != *$'\n'* && "$PREFIX" != *$'\r'* ]] ||
    fail "Installation prefix contains a newline"
  case "$PREFIX" in
    /|/usr|/usr/local|/home|/home/chronos|/home/chronos/user|/home/chronos/user/MyFiles)
      fail "Refusing broad or protected installation prefix: $PREFIX" ;;
  esac
  case "/$PREFIX/" in
    */../*|*/./*) fail "Installation prefix may not contain dot path components: $PREFIX" ;;
  esac
  local parent base
  parent=$(dirname -- "$PREFIX")
  base=$(basename -- "$PREFIX")
  [[ "$base" != "." && "$base" != ".." && -d "$parent" ]] ||
    fail "Installation prefix parent must already exist: $parent"
  parent=$(cd -- "$parent" && pwd -P)
  PREFIX="$parent/$base"
  [[ ! -L "$PREFIX" ]] || fail "Refusing symlink installation prefix: $PREFIX"
  [[ ! -e "$PREFIX" || -d "$PREFIX" ]] ||
    fail "Installation prefix is not a directory: $PREFIX"
}

detect_environment() {
  local machine os_release
  if [[ "$TESTING" == 1 ]]; then
    OS_KIND=${DESKTOPMOD_TEST_OS:-chromeos}
    OS_VERSION=${DESKTOPMOD_TEST_OS_VERSION:-test}
    machine=${DESKTOPMOD_TEST_ARCH:-aarch64}
    DEV_MODE=${DESKTOPMOD_TEST_DEV_MODE:-unknown}
  else
    if [[ -r /etc/lsb-release ]] && grep -q '^CHROMEOS_RELEASE_NAME=' /etc/lsb-release; then
      OS_KIND=chromeos
      OS_VERSION=$(sed -n 's/^CHROMEOS_RELEASE_VERSION=//p' /etc/lsb-release | head -n 1)
      OS_VERSION=${OS_VERSION//\"/}
      OS_VERSION=${OS_VERSION:-unknown}
    elif [[ -r /etc/os-release ]]; then
      OS_KIND=linux
      os_release=$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release | head -n 1)
      OS_VERSION=${os_release//\"/}
      OS_VERSION=${OS_VERSION:-unknown Linux}
    else
      OS_KIND=unknown
      OS_VERSION=unknown
    fi
    machine=$(uname -m)
    DEV_MODE=unknown
    if command -v crossystem >/dev/null 2>&1; then
      case "$(crossystem devsw_boot 2>/dev/null || true)" in
        1) DEV_MODE=enabled ;;
        0) DEV_MODE=disabled ;;
      esac
    fi
  fi

  case "$OS_KIND" in
    chromeos) ;;
    linux) fail "Ordinary Linux ($OS_VERSION) is not a supported installation target; use the browser preview." ;;
    *) fail "Could not identify ChromeOS from /etc/lsb-release; refusing installation." ;;
  esac

  case "$machine" in
    aarch64|arm64) ARCH=aarch64 ;;
    x86_64|amd64) ARCH=x86_64 ;;
    *) fail "Unsupported CPU architecture '$machine'; supported release assets are aarch64 and x86_64." ;;
  esac
}

check_prerequisites() {
  local command_name
  for command_name in curl tar sha256sum install mktemp readlink ln mv cp awk grep sed head tail tr chmod; do
    command -v "$command_name" >/dev/null 2>&1 ||
      fail "Required command is missing: $command_name"
  done
  command -v jq >/dev/null 2>&1 ||
    fail "jq is required by the installed manifest and launcher commands; install it before continuing."
}

load_manifest() {
  local line kind first second extra
  MANIFEST_PATH="$PREFIX/$MANIFEST_REL"
  if [[ ! -e "$MANIFEST_PATH" && ! -L "$MANIFEST_PATH" ]]; then
    if [[ -f "$PREFIX/.rollback/chosdm-owned" &&
      ! -f "$PREFIX/.rollback/legacy-uninstalled" ]]; then
      fail "A legacy CHOSDM installation was found. Run the new reverse.sh first, then install again; user configuration will be retained."
    fi
    return 0
  fi
  [[ -f "$MANIFEST_PATH" && ! -L "$MANIFEST_PATH" ]] ||
    fail "Ownership manifest is not a regular file: $MANIFEST_PATH"
  IFS= read -r line <"$MANIFEST_PATH" || fail "Empty ownership manifest"
  [[ "$line" == "CHOSDM-OWNERSHIP 1" ]] ||
    fail "Unsupported or damaged ownership manifest: $MANIFEST_PATH"

  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || fail "Empty entry in ownership manifest"
    read -r kind first second extra <<<"$line"
    [[ -z "${extra:-}" ]] || fail "Malformed ownership manifest entry"
    case "$kind" in
      release)
        [[ -n "$first" && "$second" =~ ^[0-9a-f]{64}$ ]] ||
          fail "Malformed release entry in ownership manifest"
        valid_version "$first" || fail "Unsafe release version in ownership manifest"
        [[ -z "${RELEASE_HASHES[$first]+present}" ]] ||
          fail "Duplicate release entry in ownership manifest"
        RELEASE_HASHES["$first"]=$second ;;
      file)
        valid_version "$first" || fail "Unsafe file release in ownership manifest"
        [[ -n "${RELEASE_HASHES[$first]+present}" ]] ||
          fail "File entry refers to an unowned release"
        case "$second" in
          bin/desktopmod|bin/desktopmod-open|bin/desktopmod-watch|bin/reverse.sh|\
          etc/folders.json|share/VERSION|share/ARCH|.chosdm-release) ;;
          *) fail "Unknown release file in ownership manifest: $second" ;;
        esac
        [[ -z "${OWNED_RELEASE_FILES[$first/$second]+present}" ]] ||
          fail "Duplicate release file in ownership manifest"
        OWNED_RELEASE_FILES["$first/$second"]=1 ;;
      link)
        case "$first" in
          current)
            [[ "$second" =~ ^releases/(v[0-9]+(\.[0-9]+){2}([+-][A-Za-z0-9.-]+)?)$ ]] ||
              fail "Unsafe current-link target in ownership manifest" ;;
          bin/desktopmod) [[ "$second" == "${WRAPPER_TARGETS[$first]}" ]] || fail "Invalid managed link" ;;
          bin/desktopmod-open) [[ "$second" == "${WRAPPER_TARGETS[$first]}" ]] || fail "Invalid managed link" ;;
          bin/desktopmod-watch) [[ "$second" == "${WRAPPER_TARGETS[$first]}" ]] || fail "Invalid managed link" ;;
          bin/reverse.sh) [[ "$second" == "${WRAPPER_TARGETS[$first]}" ]] || fail "Invalid managed link" ;;
          *) fail "Unknown path in ownership manifest: $first" ;;
        esac
        [[ -z "${OWNED_LINKS[$first]+present}" ]] ||
          fail "Duplicate link entry in ownership manifest"
        OWNED_LINKS["$first"]=$second ;;
      *) fail "Unknown ownership manifest entry: $kind" ;;
    esac
  done < <(tail -n +2 "$MANIFEST_PATH")

  local release file
  for release in "${!RELEASE_HASHES[@]}"; do
    for file in \
      bin/desktopmod bin/desktopmod-open bin/desktopmod-watch bin/reverse.sh \
      etc/folders.json share/VERSION share/ARCH .chosdm-release; do
      [[ -n "${OWNED_RELEASE_FILES[$release/$file]+present}" ]] ||
        fail "Ownership manifest is missing release file $release/$file"
    done
  done
  if [[ -n "${OWNED_LINKS[current]:-}" ]]; then
    local linked_version=${OWNED_LINKS[current]#releases/}
    [[ -n "${RELEASE_HASHES[$linked_version]+present}" ]] ||
      fail "Current link references an unowned release"
  fi
}

write_manifest() {
  local current_target=$1 tmp release link file
  tmp=$(mktemp "$PREFIX/.chosdm/ownership.XXXXXX")
  {
    printf 'CHOSDM-OWNERSHIP 1\n'
    for release in "${!RELEASE_HASHES[@]}"; do
      printf 'release %s %s\n' "$release" "${RELEASE_HASHES[$release]}"
      for file in \
        bin/desktopmod bin/desktopmod-open bin/desktopmod-watch bin/reverse.sh \
        etc/folders.json share/VERSION share/ARCH .chosdm-release; do
        printf 'file %s %s\n' "$release" "$file"
      done
    done
    printf 'link current %s\n' "$current_target"
    for link in "${!WRAPPER_TARGETS[@]}"; do
      printf 'link %s %s\n' "$link" "${WRAPPER_TARGETS[$link]}"
    done
  } >"$tmp"
  chmod 0600 "$tmp"
  mv -f -- "$tmp" "$MANIFEST_PATH"
  MANIFEST_CHANGED=1
}

safe_link() {
  local relative=$1 target=$2 path="$PREFIX/$1" existing_target temporary
  if [[ -e "$path" && ! -L "$path" ]]; then
    fail "Refusing to replace unmanaged file or directory: $path"
  fi
  if [[ -L "$path" ]]; then
    existing_target=$(readlink -- "$path")
    if [[ "$existing_target" == "$target" ]]; then
      return 0
    fi
    if [[ "$relative" != current && -z "${OWNED_LINKS[$relative]+present}" ]]; then
      fail "Refusing to replace unmanaged symlink: $path"
    fi
    if [[ "$relative" == current && -z "${OWNED_LINKS[current]+present}" ]]; then
      fail "Refusing to replace unmanaged current symlink: $path"
    fi
  else
    CREATED_LINKS+=("$relative")
  fi
  temporary="$PREFIX/.chosdm/link.$$.$RANDOM"
  if ! ln -s -- "$target" "$temporary"; then
    fail "Could not create managed symlink for $path"
  fi
  if !   mv -fT -- "$temporary" "$path"; then
    rm -f -- "$temporary"
    fail "Could not atomically update managed symlink: $path"
  fi
  [[ "$relative" != current ]] || CURRENT_CHANGED=1
}

verify_archive() {
  local listing="$STAGE/archive.list" verbose="$STAGE/archive.verbose"
  local mode name
  local -A seen=()
  local expected
  tar -tzf "$STAGE/archive.tar.gz" >"$listing" ||
    fail "Downloaded release is not a valid gzip tar archive"
  tar -tvzf "$STAGE/archive.tar.gz" >"$verbose" ||
    fail "Could not inspect downloaded release archive"

  while IFS=' ' read -r mode _ _ _ _ name; do
    [[ "$mode" == -* || "$mode" == d* ]] ||
      fail "Release archive contains a link or special file: $name"
    [[ -n "$name" ]] || fail "Could not parse an archive member"
    case "$name" in
      desktopmod/|desktopmod/bin/|desktopmod/etc/|desktopmod/share/|\
      desktopmod/bin/desktopmod|desktopmod/bin/desktopmod-open|\
      desktopmod/bin/desktopmod-watch|desktopmod/bin/reverse.sh|\
      desktopmod/etc/folders.json|desktopmod/share/VERSION|desktopmod/share/ARCH) ;;
      *) fail "Unexpected path in release archive: $name" ;;
    esac
    [[ -z "${seen[$name]+present}" ]] || fail "Duplicate archive path: $name"
    seen["$name"]=1
  done <"$verbose"

  for expected in \
    desktopmod/ desktopmod/bin/ desktopmod/etc/ desktopmod/share/ \
    desktopmod/bin/desktopmod desktopmod/bin/desktopmod-open \
    desktopmod/bin/desktopmod-watch desktopmod/bin/reverse.sh \
    desktopmod/etc/folders.json desktopmod/share/VERSION desktopmod/share/ARCH; do
    [[ -n "${seen[$expected]+present}" ]] ||
      fail "Required path is missing from release archive: $expected"
  done
}

cleanup_old_stages() {
  local stale
  shopt -s nullglob
  for stale in "$PREFIX/.chosdm"/staging.*; do
    [[ -d "$stale" && ! -L "$stale" ]] ||
      fail "Unexpected staging path; preserved: $stale"
    [[ -f "$stale/.chosdm-stage" && ! -L "$stale/.chosdm-stage" ]] ||
      fail "Unrecognized staging directory; preserved: $stale"
    cleanup_stage "$stale" ||
      fail "Could not safely remove interrupted staging directory: $stale"
  done
  shopt -u nullglob
}

main() {
  banner
  local parent latest_url asset checksum_url actual_sha expected_sha
  local release_dir marker_content current_target link
  while (($#)); do
    case "$1" in
      --version)
        (($# >= 2)) || fail "Missing value for --version"
        VERSION=$2; shift 2 ;;
      --prefix)
        (($# >= 2)) || fail "Missing value for --prefix"
        PREFIX=$2; shift 2 ;;
      --dry-run) DRY_RUN=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) usage >&2; fail "Unknown argument: $1" ;;
    esac
  done

  if [[ "$TESTING" == 1 ]]; then
    [[ -n "${DESKTOPMOD_TEST_ROOT:-}" ]] ||
      fail "Test mode requires DESKTOPMOD_TEST_ROOT"
    [[ "$PREFIX" == "$DESKTOPMOD_TEST_ROOT/"* ]] ||
      fail "Test mode only permits prefixes beneath DESKTOPMOD_TEST_ROOT"
  fi

  step "environment checks" "Validating installation target and ChromeOS environment..."
  normalize_prefix
  detect_environment
  check_prerequisites
  info "Environment check passed; target is $PREFIX."
  parent=$(dirname -- "$PREFIX")
  [[ -w "$parent" ]] || fail "Cannot write installation prefix parent: $parent (no elevation is attempted)"
  [[ ! -e "$PREFIX" || -w "$PREFIX" ]] ||
    fail "Cannot write installation prefix: $PREFIX (no elevation is attempted)"

  step "architecture detection" "Selected $ARCH architecture for $OS_KIND $OS_VERSION."
  if [[ -z "$VERSION" ]]; then
    step "release discovery" "Resolving the latest CHOSDM release..."
    latest_url=$(curl --fail --silent --show-error --location --proto '=https' \
      --proto-redir '=https' --output /dev/null \
      --write-out '%{url_effective}' "$REPOSITORY_URL/releases/latest") ||
      fail "Could not resolve the latest stable GitHub release"
    VERSION=${latest_url##*/}
  fi
  valid_version "$VERSION" ||
    fail "Release tag is not a supported semantic version: $VERSION"
  step "release selection" "Preparing CHOSDM release $VERSION."

  info "Version: $VERSION"
  info "ChromeOS version: $OS_VERSION"
  info "Architecture: $ARCH"
  info "Developer Mode: $DEV_MODE (informational; permissions are checked separately)"
  info "Compatibility: ChromeOS user-space tools only; native Ash desktop icons are not implemented."
  info "Installation location: $PREFIX"

  asset="chosdm-$VERSION-$ARCH.tar.gz"
  checksum_url="$REPOSITORY_URL/releases/download/$VERSION/SHA256SUMS"
  info "Release package: $asset"
  if (( DRY_RUN )); then
    step "dry run" "Dry run complete; no files were changed."
    return 0
  fi

  step "installation" "Creating CHOSDM directories under $PREFIX..."
  install -d -m 0755 "$PREFIX"
  for directory in "$PREFIX/.chosdm" "$PREFIX/releases" "$PREFIX/bin" "$PREFIX/etc"; do
    [[ ! -L "$directory" && ( ! -e "$directory" || -d "$directory" ) ]] ||
      fail "Refusing symlink or non-directory install path: $directory"
  done
  install -d -m 0755 "$PREFIX/.chosdm" "$PREFIX/releases" "$PREFIX/bin"
  for directory in "$PREFIX/.chosdm" "$PREFIX/releases" "$PREFIX/bin"; do
    [[ ! -L "$directory" && -d "$directory" ]] ||
      fail "Refusing symlink or non-directory install path: $directory"
  done
  step "configuration" "Loading ownership and preserving existing configuration..."
  load_manifest
  step "cleanup" "Checking for interrupted staging directories..."
  cleanup_old_stages
  MANIFEST_PATH="$PREFIX/$MANIFEST_REL"
  if [[ -f "$MANIFEST_PATH" ]]; then
    MANIFEST_EXISTED=1
  fi

  STAGE=$(mktemp -d "$PREFIX/.chosdm/staging.XXXXXX")
  printf 'CHOSDM staging v1\n' >"$STAGE/.chosdm-stage"
  if (( MANIFEST_EXISTED )); then
    cp -p -- "$MANIFEST_PATH" "$STAGE/ownership.before"
  else
    : >"$STAGE/ownership.was-absent"
  fi

  local base_url="$REPOSITORY_URL/releases/download/$VERSION"
  step "downloads" "Downloading SHA256SUMS and $asset..."
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --output "$STAGE/SHA256SUMS" "$checksum_url" ||
    fail "Download failed for SHA256SUMS"
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --output "$STAGE/archive.tar.gz" \
    "$base_url/$asset" ||
    fail "Download failed for $asset"

  expected_sha=$(awk -v asset="$asset" '$2 == asset || $2 == "*" asset { print $1 }' \
    "$STAGE/SHA256SUMS")
  [[ "$expected_sha" =~ ^[0-9a-f]{64}$ ]] ||
    fail "SHA256SUMS has no unique valid entry for $asset"
  [[ $(awk -v asset="$asset" '$2 == asset || $2 == "*" asset { count++ } END { print count+0 }' \
    "$STAGE/SHA256SUMS") == 1 ]] || fail "SHA256SUMS contains duplicate entries for $asset"
  actual_sha=$(sha256sum "$STAGE/archive.tar.gz")
  actual_sha=${actual_sha%% *}
  step "verification" "Verifying release checksum and package contents..."
  [[ "$actual_sha" == "$expected_sha" ]] ||
    fail "SHA-256 mismatch for $asset"
  info "SHA-256 verified."

  verify_archive
  tar --no-same-owner --no-same-permissions -xzf "$STAGE/archive.tar.gz" -C "$STAGE" ||
    fail "Could not extract the verified release archive"
  chmod 0755 \
    "$STAGE/desktopmod/bin/desktopmod" \
    "$STAGE/desktopmod/bin/desktopmod-open" \
    "$STAGE/desktopmod/bin/desktopmod-watch" \
    "$STAGE/desktopmod/bin/reverse.sh"
  chmod 0644 \
    "$STAGE/desktopmod/etc/folders.json" \
    "$STAGE/desktopmod/share/VERSION" \
    "$STAGE/desktopmod/share/ARCH"
  [[ -f "$STAGE/desktopmod/share/VERSION" &&
    $(cat "$STAGE/desktopmod/share/VERSION") == "$VERSION" ]] ||
    fail "Release package version does not match the selected release"
  [[ -f "$STAGE/desktopmod/share/ARCH" &&
    $(cat "$STAGE/desktopmod/share/ARCH") == "$ARCH" ]] ||
    fail "Release package architecture does not match this device"
  if [[ -e "$PREFIX/etc/folders.json" || -L "$PREFIX/etc/folders.json" ]]; then
    [[ -f "$PREFIX/etc/folders.json" && ! -L "$PREFIX/etc/folders.json" ]] ||
      fail "Refusing symlink or non-file configuration path: $PREFIX/etc/folders.json"
    jq -e 'type == "object" and (.folders | type == "object") and (.pinned | type == "array")' \
      "$PREFIX/etc/folders.json" >/dev/null ||
      fail "Existing configuration is invalid and has been preserved."
  fi

  release_dir="$PREFIX/releases/$VERSION"
  NEW_RELEASE=$release_dir
  if [[ -n "${RELEASE_HASHES[$VERSION]+present}" ]]; then
    [[ "${RELEASE_HASHES[$VERSION]}" == "$actual_sha" ]] ||
      fail "Installed release tag was republished with different contents; refusing mutable release"
    [[ -d "$release_dir" && ! -L "$release_dir" ]] ||
      fail "Ownership manifest references a missing release: $release_dir"
    marker_content=$(cat "$release_dir/.chosdm-release" 2>/dev/null || true)
    [[ "$marker_content" == "CHOSDM-RELEASE $VERSION $actual_sha" ]] ||
      fail "Installed release marker does not match its ownership record"
  else
    if [[ -e "$release_dir" || -L "$release_dir" ]]; then
      if [[ -d "$release_dir" && ! -L "$release_dir" ]]; then
        marker_content=$(cat "$release_dir/.chosdm-release" 2>/dev/null || true)
        if [[ "$marker_content" == "CHOSDM-RELEASE $VERSION $actual_sha" ]]; then
          cleanup_release "$release_dir"
        else
          fail "Release path already exists and is not owned by CHOSDM: $release_dir"
        fi
      else
        fail "Release path already exists and is not a directory: $release_dir"
      fi
    fi
    printf 'CHOSDM-RELEASE %s %s\n' "$VERSION" "$actual_sha" \
      >"$STAGE/desktopmod/.chosdm-release"
    mv -- "$STAGE/desktopmod" "$release_dir"
    RELEASE_CREATED=1
    RELEASE_HASHES["$VERSION"]=$actual_sha
  fi

  if [[ -L "$PREFIX/current" ]]; then
    OLD_CURRENT=$(readlink -- "$PREFIX/current")
    case "$OLD_CURRENT" in
      releases/*) ;;
      *) fail "Refusing unexpected current-link target: $OLD_CURRENT" ;;
    esac
    [[ -n "${OWNED_LINKS[current]+present}" ]] ||
      fail "Refusing unmanaged current symlink: $PREFIX/current"
    linked_version=${OLD_CURRENT#releases/}
    [[ -n "${RELEASE_HASHES[$linked_version]+present}" ]] ||
      fail "Current symlink points to an unowned release"
  elif [[ -e "$PREFIX/current" ]]; then
    fail "Refusing unmanaged current path: $PREFIX/current"
  fi

  for link in "${!WRAPPER_TARGETS[@]}"; do
    if [[ -e "$PREFIX/$link" || -L "$PREFIX/$link" ]]; then
      [[ -n "${OWNED_LINKS[$link]+present}" ]] ||
        fail "Refusing unmanaged installation path: $PREFIX/$link"
    fi
  done

  current_target="releases/$VERSION"
  write_manifest "$current_target"
  for link in "${!WRAPPER_TARGETS[@]}"; do
    safe_link "$link" "${WRAPPER_TARGETS[$link]}"
  done
  safe_link current "$current_target"

  step "configuration" "Installing the initial configuration or preserving the existing manifest..."
  if [[ ! -e "$PREFIX/etc/folders.json" && ! -L "$PREFIX/etc/folders.json" ]]; then
    install -d -m 0755 "$PREFIX/etc"
    CONFIG_TMP=$(mktemp "$PREFIX/etc/.folders.json.XXXXXX")
    install -m 0644 "$release_dir/etc/folders.json" "$CONFIG_TMP"
    ln -- "$CONFIG_TMP" "$PREFIX/etc/folders.json" ||
      fail "Could not create the initial manifest without replacing an existing file"
    rm -f -- "$CONFIG_TMP"
    CONFIG_TMP=""
  elif [[ -L "$PREFIX/etc/folders.json" || ! -f "$PREFIX/etc/folders.json" ]]; then
    fail "Refusing symlink or non-file configuration path: $PREFIX/etc/folders.json"
  fi

  COMMITTED=1
  step "completion" "CHOSDM installation completed successfully."
  info "Installed version: $VERSION"
  info "Configuration preserved at $PREFIX/etc/folders.json"
  info "Logs are stored under $PREFIX/logs when launcher commands run."
  info "Native desktop icons are not provided; this package does not modify Ash."
  info "Check installation: $PREFIX/bin/desktopmod check"
  info "Uninstall: $PREFIX/bin/reverse.sh"
}

main "$@"
