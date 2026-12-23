#!/usr/bin/env bash

set -Eeuo pipefail

readonly PREFIX_DEFAULT="/usr/local/desktopmod"
readonly MANIFEST_REL=".chosdm/ownership.tsv"

PREFIX=${DESKTOPMOD_PREFIX:-$PREFIX_DEFAULT}
DRY_RUN=0
YES=0
PURGE_DATA=0
TESTING=${DESKTOPMOD_TESTING:-0}
declare -A RELEASE_HASHES=()
declare -A OWNED_LINKS=()
declare -A OWNED_RELEASE_FILES=()
declare -A ORPHAN_HASHES=()
declare -a ORPHAN_STAGES=()
CURRENT_STEP="startup"

declare -A WRAPPER_TARGETS=(
  ["bin/desktopmod"]="../current/bin/desktopmod"
  ["bin/desktopmod-open"]="../current/bin/desktopmod-open"
  ["bin/desktopmod-watch"]="../current/bin/desktopmod-watch"
  ["bin/reverse.sh"]="../current/bin/reverse.sh"
)

usage() {
  cat <<'EOF'
Usage: bash reverse.sh [--prefix PATH] [--dry-run] [--yes] [--purge-data]

By default the uninstaller removes only CHOSDM-owned release files and links.
Configuration and logs are preserved. --purge-data explicitly removes the
known CHOSDM manifest and log files. Without --yes, an interactive confirmation
is required.
EOF
}

banner() {
  printf '========================================\n'
  printf '  CHOSDM Uninstaller\n'
  printf '  ChromeOS user-space removal\n'
  printf '========================================\n'
}

fail() {
  printf 'CHOSDM uninstaller: ERROR: Step failed - %s: %s\n' "$CURRENT_STEP" "$*" >&2
  printf 'CHOSDM uninstaller: ERROR: Check terminal output and $PREFIX/logs for launcher logs; ownership data is preserved for recovery.\n' >&2
  exit 1
}

step() {
  CURRENT_STEP=$1
  printf 'CHOSDM uninstaller: [%s] %s\n' "$CURRENT_STEP" "$2"
}

valid_version() {
  [[ "$1" =~ ^v[0-9]+(\.[0-9]+){2}([+-][A-Za-z0-9.-]+)?$ ]]
}

normalize_prefix() {
  [[ "$PREFIX" == /* ]] || fail "Installation prefix must be absolute: $PREFIX"
  [[ "$PREFIX" != *$'\n'* && "$PREFIX" != *$'\r'* ]] ||
    fail "Installation prefix contains a newline"
  case "$PREFIX" in
    /|/usr|/usr/local|/home|/home/chronos|/home/chronos/user|/home/chronos/user/MyFiles)
      fail "Refusing broad or protected uninstall prefix: $PREFIX" ;;
  esac
  case "/$PREFIX/" in
    */../*|*/./*) fail "Installation prefix may not contain dot path components: $PREFIX" ;;
  esac
  local parent base
  parent=$(dirname -- "$PREFIX")
  base=$(basename -- "$PREFIX")
  [[ -d "$parent" ]] || fail "Installation prefix parent does not exist: $parent"
  parent=$(cd -- "$parent" && pwd -P)
  PREFIX="$parent/$base"
  [[ ! -L "$PREFIX" ]] || fail "Refusing symlink installation prefix: $PREFIX"
}

load_manifest() {
  local manifest="$PREFIX/$MANIFEST_REL" line kind first second extra
  [[ -e "$manifest" || -L "$manifest" ]] || return 1
  [[ -f "$manifest" && ! -L "$manifest" ]] ||
    fail "Ownership manifest is not a regular file: $manifest"
  IFS= read -r line <"$manifest" || fail "Empty ownership manifest"
  [[ "$line" == "CHOSDM-OWNERSHIP 1" ]] ||
    fail "Unsupported or damaged ownership manifest: $manifest"
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || fail "Empty ownership manifest entry"
    read -r kind first second extra <<<"$line"
    [[ -z "${extra:-}" ]] || fail "Malformed ownership manifest entry"
    case "$kind" in
      release)
        valid_version "$first" || fail "Unsafe release version in ownership manifest"
        [[ "$second" =~ ^[0-9a-f]{64}$ ]] ||
          fail "Malformed release checksum in ownership manifest"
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
          bin/desktopmod|bin/desktopmod-open|bin/desktopmod-watch|bin/reverse.sh)
            [[ "$second" == "${WRAPPER_TARGETS[$first]}" ]] ||
              fail "Invalid managed link target in ownership manifest" ;;
          *) fail "Unknown path in ownership manifest: $first" ;;
        esac
        [[ -z "${OWNED_LINKS[$first]+present}" ]] ||
          fail "Duplicate link entry in ownership manifest"
        OWNED_LINKS["$first"]=$second ;;
      *) fail "Unknown ownership manifest entry: $kind" ;;
    esac
  done < <(tail -n +2 "$manifest")
  local version file link
  for version in "${!RELEASE_HASHES[@]}"; do
    for file in \
      bin/desktopmod bin/desktopmod-open bin/desktopmod-watch bin/reverse.sh \
      etc/folders.json share/VERSION share/ARCH .chosdm-release; do
      [[ -n "${OWNED_RELEASE_FILES[$version/$file]+present}" ]] ||
        fail "Ownership manifest is missing release file $version/$file"
    done
  done
  for link in current "${!WRAPPER_TARGETS[@]}"; do
    [[ -n "${OWNED_LINKS[$link]+present}" ]] ||
      fail "Ownership manifest is missing managed link $link"
  done
  [[ -n "${OWNED_LINKS[current]:-}" ]] ||
    fail "Ownership manifest does not describe the current release link"
  local current_version=${OWNED_LINKS[current]#releases/}
  [[ -n "${RELEASE_HASHES[$current_version]+present}" ]] ||
    fail "Ownership manifest points to an unowned current release"
  return 0
}

list_plan() {
  local release version rel
  printf 'CHOSDM files and links to remove:\n'
  for rel in "${!OWNED_LINKS[@]}"; do
    printf '  %s/%s\n' "$PREFIX" "$rel"
  done
  for version in "${!RELEASE_HASHES[@]}"; do
    release="$PREFIX/releases/$version"
    for rel in "${!OWNED_RELEASE_FILES[@]}"; do
      [[ "$rel" == "$version/"* ]] || continue
      rel=${rel#"$version/"}
      printf '  %s/%s\n' "$release" "$rel"
    done
  done
  if (( PURGE_DATA )); then
    printf 'Known user data requested for deletion:\n'
    printf '  %s\n' \
      "$PREFIX/etc/folders.json" \
      "$PREFIX/logs/launch.queue" \
      "$PREFIX/logs/launcher.log" \
      "$PREFIX/logs/chosdm-files.txt" \
      "$PREFIX/logs/sync.lock"
  else
    printf 'Preserving configuration and logs under %s\n' "$PREFIX"
  fi
}

confirm() {
  step "confirmation" "Confirming removal permission..."
  (( YES )) && {
    step "confirmation" "Removal confirmed by --yes; no prompt is required."
    return 0
  }
  [[ -r /dev/tty && -w /dev/tty ]] ||
    fail "No interactive terminal; review with --dry-run, then rerun with --yes"
  local answer
  printf 'Proceed with CHOSDM removal? [y/N] ' >/dev/tty
  IFS= read -r answer </dev/tty || fail "Could not read confirmation"
  [[ "$answer" == y || "$answer" == Y || "$answer" == yes || "$answer" == YES ]] ||
    fail "Removal cancelled"
}

remove_link_if_owned() {
  local relative=$1 expected=$2 path="$PREFIX/$1" actual linked_version
  [[ -e "$path" || -L "$path" ]] || return 0
  [[ -L "$path" ]] || {
    printf 'CHOSDM uninstaller: preserving replaced non-symlink: %s\n' "$path" >&2
    return 1
  }
  actual=$(readlink -- "$path")
  if [[ "$relative" == current ]]; then
    case "$actual" in
      releases/*)
        linked_version=${actual#releases/}
        [[ -n "${RELEASE_HASHES[$linked_version]+present}" ]] || {
          printf 'CHOSDM uninstaller: preserving link to unowned release: %s\n' "$path" >&2
          return 1
        } ;;
      *)
        printf 'CHOSDM uninstaller: preserving changed current link: %s\n' "$path" >&2
        return 1 ;;
    esac
    rm -f -- "$path"
    return 0
  fi
  [[ "$actual" == "$expected" ]] || {
    printf 'CHOSDM uninstaller: preserving changed symlink: %s\n' "$path" >&2
    return 1
  }
  rm -f -- "$path"
}

remove_release() {
  local version=$1 hash=$2 unmanifested=${3:-0}
  local directory file entry release="$PREFIX/releases/$1"
  local -a entries=()
  [[ -e "$release" || -L "$release" ]] || return 0
  [[ -d "$release" && ! -L "$release" ]] || {
    printf 'CHOSDM uninstaller: preserving non-directory release path: %s\n' "$release" >&2
    return 1
  }
  [[ ! -L "$release/bin" && ! -L "$release/etc" && ! -L "$release/share" ]] || {
    printf 'CHOSDM uninstaller: preserving release with symlinked directories: %s\n' "$release" >&2
    return 1
  }
  local marker="$release/.chosdm-release"
  [[ -f "$marker" && ! -L "$marker" ]] || {
    printf 'CHOSDM uninstaller: preserving release without a valid marker: %s\n' "$release" >&2
    return 1
  }
  [[ $(cat "$marker") == "CHOSDM-RELEASE $version $hash" ]] || {
    printf 'CHOSDM uninstaller: release marker does not match ownership record: %s\n' "$release" >&2
    return 1
  }
  for file in \
    bin/desktopmod bin/desktopmod-open bin/desktopmod-watch \
    bin/reverse.sh etc/folders.json share/VERSION share/ARCH; do
    if (( unmanifested == 0 )); then
      [[ -n "${OWNED_RELEASE_FILES[$version/$file]+present}" ]] ||
        fail "Ownership manifest does not authorize removal of $release/$file"
    fi
    if [[ -e "$release/$file" || -L "$release/$file" ]]; then
      [[ -f "$release/$file" && ! -L "$release/$file" ]] || {
        printf 'CHOSDM uninstaller: preserving changed package path: %s\n' "$release/$file" >&2
        return 1
      }
      rm -f -- "$release/$file"
    fi
  done
  if (( unmanifested == 0 )); then
    [[ -n "${OWNED_RELEASE_FILES[$version/.chosdm-release]+present}" ]] ||
      fail "Ownership manifest does not authorize removal of $marker"
  fi
  for directory in bin etc share; do
    if [[ -d "$release/$directory" ]]; then
      rmdir "$release/$directory" 2>/dev/null || {
        printf 'CHOSDM uninstaller: preserving unrecognized files in %s\n' \
          "$release/$directory" >&2
        return 1
      }
    fi
  done
  shopt -s nullglob dotglob
  entries=("$release"/*)
  shopt -u nullglob dotglob
  for entry in "${entries[@]}"; do
    [[ "${entry##*/}" == .chosdm-release ]] || {
      printf 'CHOSDM uninstaller: preserving unrecognized file in %s\n' "$release" >&2
      return 1
    }
  done
  rm -f -- "$marker"
  rmdir "$release" 2>/dev/null || {
    printf 'CHOSDM uninstaller: preserving unrecognized files in %s\n' "$release" >&2
    return 1
  }
}

remove_partial_stage() {
  local stage=$1 file directory
  [[ -d "$stage" && ! -L "$stage" ]] || return 1
  [[ -f "$stage/.chosdm-stage" && ! -L "$stage/.chosdm-stage" &&
    $(cat "$stage/.chosdm-stage") == "CHOSDM staging v1" ]] || {
    printf 'CHOSDM uninstaller: preserving unrecognized staging path: %s\n' "$stage" >&2
    return 1
  }
  for file in archive.tar.gz SHA256SUMS archive.list archive.verbose ownership.before ownership.was-absent; do
    if [[ -e "$stage/$file" || -L "$stage/$file" ]]; then
      [[ -f "$stage/$file" && ! -L "$stage/$file" ]] || {
        printf 'CHOSDM uninstaller: preserving changed staging file: %s\n' "$stage/$file" >&2
        return 1
      }
      rm -f -- "$stage/$file"
    fi
  done
  if [[ -e "$stage/desktopmod" || -L "$stage/desktopmod" ]]; then
    [[ -d "$stage/desktopmod" && ! -L "$stage/desktopmod" ]] || {
      printf 'CHOSDM uninstaller: preserving changed staging payload: %s\n' "$stage/desktopmod" >&2
      return 1
    }
    for directory in bin etc share; do
      [[ ! -L "$stage/desktopmod/$directory" ]] || {
        printf 'CHOSDM uninstaller: preserving symlinked staging directory: %s\n' \
          "$stage/desktopmod/$directory" >&2
        return 1
      }
    done
    for file in \
      bin/desktopmod bin/desktopmod-open bin/desktopmod-watch bin/reverse.sh \
      etc/folders.json share/VERSION share/ARCH .chosdm-release; do
      if [[ -e "$stage/desktopmod/$file" || -L "$stage/desktopmod/$file" ]]; then
        [[ -f "$stage/desktopmod/$file" && ! -L "$stage/desktopmod/$file" ]] || {
          printf 'CHOSDM uninstaller: preserving changed staging payload file: %s\n' \
            "$stage/desktopmod/$file" >&2
          return 1
        }
        rm -f -- "$stage/desktopmod/$file"
      fi
    done
    for directory in bin etc share; do
      [[ ! -d "$stage/desktopmod/$directory" ]] ||
        rmdir "$stage/desktopmod/$directory" 2>/dev/null || {
          printf 'CHOSDM uninstaller: preserving unrecognized staging files in %s\n' \
            "$stage/desktopmod/$directory" >&2
          return 1
        }
    done
    rmdir "$stage/desktopmod" 2>/dev/null || {
      printf 'CHOSDM uninstaller: preserving unrecognized staging files in %s\n' "$stage" >&2
      return 1
    }
  fi
  rm -f -- "$stage/.chosdm-stage"
  rmdir "$stage" 2>/dev/null || {
    printf 'CHOSDM uninstaller: preserving unrecognized staging files in %s\n' "$stage" >&2
    return 1
  }
}

find_partial_install() {
  local release version marker line kind tagged_version hash stage
  shopt -s nullglob
  for release in "$PREFIX"/releases/v*; do
    [[ -d "$release" && ! -L "$release" ]] || continue
    version=${release##*/}
    valid_version "$version" || continue
    marker="$release/.chosdm-release"
    [[ -f "$marker" && ! -L "$marker" ]] || continue
    read -r kind tagged_version hash <"$marker" || continue
    [[ "$kind" == CHOSDM-RELEASE && "$tagged_version" == "$version" &&
      "$hash" =~ ^[0-9a-f]{64}$ ]] || continue
    ORPHAN_HASHES["$version"]=$hash
  done
  for stage in "$PREFIX/.chosdm"/staging.*; do
    [[ -d "$stage" && ! -L "$stage" ]] || continue
    [[ -f "$stage/.chosdm-stage" && ! -L "$stage/.chosdm-stage" ]] || continue
    [[ $(cat "$stage/.chosdm-stage") == "CHOSDM staging v1" ]] || continue
    ORPHAN_STAGES+=("$stage")
  done
  shopt -u nullglob
}

uninstall_partial() {
  step "partial cleanup" "Inspecting and removing only marked partial CHOSDM paths..."
  local version stage
  printf 'Partial CHOSDM installation detected; only marked staging/release paths will be touched:\n'
  for version in "${!ORPHAN_HASHES[@]}"; do
    printf '  %s/releases/%s (marked partial release)\n' "$PREFIX" "$version"
    printf '    known package files and marker only\n'
  done
  for stage in "${ORPHAN_STAGES[@]}"; do
    printf '  %s\n' "$stage"
  done
  (( DRY_RUN )) && return 0
  confirm
  for version in "${!ORPHAN_HASHES[@]}"; do
    remove_release "$version" "${ORPHAN_HASHES[$version]}" 1 ||
      fail "Could not safely remove partial release $version"
  done
  for stage in "${ORPHAN_STAGES[@]}"; do
    remove_partial_stage "$stage" || fail "Could not safely remove staging directory $stage"
  done
  rmdir "$PREFIX/.chosdm" "$PREFIX/releases" 2>/dev/null || true
  step "cleanup" "Partial CHOSDM installation removed; user data was preserved."
}

purge_known_data() {
  local path
  for path in \
    "$PREFIX/etc/folders.json" \
    "$PREFIX/logs/launch.queue" \
    "$PREFIX/logs/launcher.log" \
    "$PREFIX/logs/chosdm-files.txt" \
    "$PREFIX/logs/sync.lock"; do
    if [[ -e "$path" || -L "$path" ]]; then
      [[ -f "$path" && ! -L "$path" ]] || {
        printf 'CHOSDM uninstaller: preserving non-file user data: %s\n' "$path" >&2
        continue
      }
      rm -f -- "$path"
    fi
  done
  rmdir "$PREFIX/etc" "$PREFIX/logs" 2>/dev/null || true
}

uninstall_legacy() {
  step "legacy cleanup" "Detecting and removing legacy CHOSDM executables safely..."
  local backup="$PREFIX/.rollback"
  [[ ! -L "$backup" ]] || fail "Refusing symlink legacy rollback path: $backup"
  [[ -f "$backup/chosdm-owned" && ! -L "$backup/chosdm-owned" ]] ||
    fail "No CHOSDM ownership manifest found; nothing was removed."
  printf 'Legacy CHOSDM installation detected. Removing only its executable files;\n'
  printf 'configuration, logs, desktop shortcuts, and rollback backups are preserved.\n'
  for key in bin/desktopmod bin/desktopmod-open bin/desktopmod-watch bin/desktopmod-icon; do
    if [[ -f "$backup/recorded/$key" && ! -L "$backup/recorded/$key" ]]; then
      printf '  %s/%s\n' "$PREFIX" "$key"
    fi
  done
  (( DRY_RUN )) && return 0
  confirm
  local key target temp failed=0
  for key in bin/desktopmod bin/desktopmod-open bin/desktopmod-watch bin/desktopmod-icon; do
    target="$PREFIX/$key"
    [[ -f "$backup/recorded/$key" && ! -L "$backup/recorded/$key" ]] || continue
    if [[ -f "$backup/original/$key" && ! -L "$backup/original/$key" ]]; then
      [[ ! -L "$target" && ( ! -e "$target" || -f "$target" ) ]] || {
        printf 'CHOSDM uninstaller: preserving changed path: %s\n' "$target" >&2
        failed=1
        continue
      }
      temp=$(mktemp "$(dirname -- "$target")/.chosdm-restore.XXXXXX")
      cp -p -- "$backup/original/$key" "$temp"
      mv -f -- "$temp" "$target"
    elif [[ -f "$backup/absent/$key" && ! -L "$backup/absent/$key" ]]; then
      if [[ -e "$target" || -L "$target" ]]; then
        if [[ -f "$target" && ! -L "$target" ]]; then
          rm -f -- "$target"
        else
          printf 'CHOSDM uninstaller: preserving changed path: %s\n' "$target" >&2
          failed=1
        fi
      fi
    fi
  done
  (( failed == 0 )) || fail "Some legacy paths were changed and remain; no migration marker was written."
  : >"$backup/legacy-uninstalled"
  step "cleanup" "Legacy executables removed. Preserved rollback data at $backup"
}

main() {
  banner
  while (($#)); do
    case "$1" in
      --prefix)
        (($# >= 2)) || fail "Missing value for --prefix"
        PREFIX=$2; shift 2 ;;
      --dry-run) DRY_RUN=1; shift ;;
      --yes) YES=1; shift ;;
      --purge-data) PURGE_DATA=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) usage >&2; fail "Unknown argument: $1" ;;
    esac
  done
  if [[ "$TESTING" == 1 ]]; then
    [[ -n "${DESKTOPMOD_TEST_ROOT:-}" && "$PREFIX" == "$DESKTOPMOD_TEST_ROOT/"* ]] ||
      fail "Test mode only permits prefixes beneath DESKTOPMOD_TEST_ROOT"
  fi
  step "environment checks" "Validating uninstall target and safe ownership paths..."
  normalize_prefix
  local directory
  for directory in \
    "$PREFIX/.chosdm" "$PREFIX/releases" "$PREFIX/bin" "$PREFIX/etc" \
    "$PREFIX/logs" "$PREFIX/.rollback"; do
    [[ ! -L "$directory" && ( ! -e "$directory" || -d "$directory" ) ]] ||
      fail "Refusing symlink or non-directory install path: $directory"
  done

  step "ownership scan" "Loading CHOSDM ownership information..."
  if ! load_manifest; then
    if [[ -f "$PREFIX/.rollback/chosdm-owned" ]]; then
      uninstall_legacy
    else
      find_partial_install
      if ((${#ORPHAN_HASHES[@]} || ${#ORPHAN_STAGES[@]})); then
        uninstall_partial
      else
        printf 'CHOSDM is not installed at %s; nothing to remove.\n' "$PREFIX"
      fi
    fi
    return 0
  fi

  step "removal plan" "Preparing a complete list of CHOSDM-owned paths..."
  list_plan
  (( DRY_RUN )) && return 0
  confirm

  step "removal" "Removing CHOSDM-owned links and release files..."
  local failed=0 path target version hash
  for path in "${!OWNED_LINKS[@]}"; do
    target=${OWNED_LINKS[$path]}
    remove_link_if_owned "$path" "$target" || failed=1
  done
  for version in "${!RELEASE_HASHES[@]}"; do
    hash=${RELEASE_HASHES[$version]}
    remove_release "$version" "$hash" || failed=1
  done
  (( failed == 0 )) ||
    fail "Some changed or unrecognized paths were preserved; ownership manifest remains for review."

  rm -f -- "$PREFIX/$MANIFEST_REL"
  rmdir "$PREFIX/.chosdm" "$PREFIX/bin" "$PREFIX/releases" 2>/dev/null || true
  (( PURGE_DATA )) && purge_known_data
  step "cleanup" "Finalizing removal and reporting preserved or purged user data..."
  printf 'CHOSDM removed. Configuration and logs were %s.\n' \
    "$([[ "$PURGE_DATA" == 1 ]] && printf 'purged where recognized' || printf 'preserved')"
}

main "$@"
