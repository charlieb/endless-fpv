#!/usr/bin/env bash
# Build versioned release distributables for Godot FPV Fixed-Wing Simulator.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
APP_SLUG="godot-fpv-sim"
TARGETS="linux"
RUN_TESTS=1
KEEP_STAGING=0

usage() {
	cat <<'EOF'
Usage: tools/build_distributable.sh [options]

Exports release builds, bundles player documentation and Godot's license
notice, creates versioned zip archives, verifies checksums, and smoke-tests
the packaged Linux build.

Options:
  --targets <list>   Comma- or space-separated targets: linux, windows
                     (default: linux)
  --all              Shorthand for --targets linux,windows
  --skip-tests       Skip ./tests/run_headless.sh (not recommended for releases)
  --keep-staging     Keep dist/.staging for inspection
  -h, --help         Show this help

Environment:
  GODOT_BIN          Godot 4.x editor binary (default: godot)
  DIST_DIR           Output directory (default: <project>/dist)
  GODOT_TEMPLATES_DIR
                     Override the export templates directory
EOF
}

die() {
	echo "ERROR: $*" >&2
	exit 1
}

while (($# > 0)); do
	case "$1" in
		--targets)
			[[ $# -ge 2 ]] || die "--targets requires a value"
			TARGETS="$2"
			shift 2
			;;
		--targets=*)
			TARGETS="${1#*=}"
			shift
			;;
		--all)
			TARGETS="linux windows"
			shift
			;;
		--skip-tests)
			RUN_TESTS=0
			shift
			;;
		--keep-staging)
			KEEP_STAGING=1
			shift
			;;
		-h | --help)
			usage
			exit 0
			;;
		*)
			usage >&2
			die "Unknown option: $1"
			;;
	esac
done

command -v "$GODOT_BIN" >/dev/null 2>&1 || die "Godot binary not found: $GODOT_BIN (set GODOT_BIN)"
for tool in zip unzip sha256sum timeout sed; do
	command -v "$tool" >/dev/null 2>&1 || die "Required tool not found: $tool"
done

TARGETS="${TARGETS//,/ }"
read -r -a TARGET_LIST <<<"$TARGETS"
((${#TARGET_LIST[@]} > 0)) || die "No build targets selected"

declare -a SELECTED=()
declare -A SEEN=()
for target in "${TARGET_LIST[@]}"; do
	case "$target" in
		linux | windows) ;;
		*) die "Unsupported target '$target' (expected: linux, windows)" ;;
	esac
	if [[ -z "${SEEN[$target]:-}" ]]; then
		SELECTED+=("$target")
		SEEN[$target]=1
	fi
done

VERSION="$(sed -n 's/^config\/version="\([^"]*\)".*/\1/p' "$ROOT_DIR/project.godot" | head -n 1)"
[[ -n "$VERSION" ]] || die "Could not read application/config/version from project.godot"
[[ -f "$ROOT_DIR/export_presets.cfg" ]] || die "Missing export_presets.cfg"
[[ -f "$ROOT_DIR/packaging/README.txt" ]] || die "Missing packaging/README.txt"
[[ -f "$ROOT_DIR/packaging/GODOT_LICENSE.txt" ]] || die "Missing packaging/GODOT_LICENSE.txt"

GODOT_VERSION_RAW="$("$GODOT_BIN" --version | head -n 1)"
ENGINE_TEMPLATE_VERSION="$(printf '%s\n' "$GODOT_VERSION_RAW" | sed -E 's/^([0-9]+\.[0-9]+(\.[0-9]+)?\.[a-z0-9]+).*/\1/')"
[[ "$ENGINE_TEMPLATE_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?\.[a-z0-9]+$ ]] || die "Could not determine export template version from '$GODOT_VERSION_RAW'"
TEMPLATES_DIR="${GODOT_TEMPLATES_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates/$ENGINE_TEMPLATE_VERSION}"

template_file_for() {
	case "$1" in
		linux) echo "linux_release.x86_64" ;;
		windows) echo "windows_release_x86_64.exe" ;;
	esac
}

preset_for() {
	case "$1" in
		linux) echo "Linux" ;;
		windows) echo "Windows Desktop" ;;
	esac
}

binary_for() {
	case "$1" in
		linux) echo "$APP_SLUG.x86_64" ;;
		windows) echo "$APP_SLUG.exe" ;;
	esac
}

platform_tag_for() {
	case "$1" in
		linux) echo "linux-x86_64" ;;
		windows) echo "windows-x86_64" ;;
	esac
}

declare -a MISSING_TEMPLATES=()
for target in "${SELECTED[@]}"; do
	template_path="$TEMPLATES_DIR/$(template_file_for "$target")"
	if [[ ! -f "$template_path" ]]; then
		MISSING_TEMPLATES+=("$template_path")
	fi
done

if ((${#MISSING_TEMPLATES[@]} > 0)); then
	RELEASE_TAG="${ENGINE_TEMPLATE_VERSION%.*}-${ENGINE_TEMPLATE_VERSION##*.}"
	TEMPLATES_URL="https://github.com/godotengine/godot-builds/releases/download/${RELEASE_TAG}/Godot_v${RELEASE_TAG}_export_templates.tpz"
	{
		echo "ERROR: Missing Godot export templates for ${GODOT_VERSION_RAW}:"
		for path in "${MISSING_TEMPLATES[@]}"; do
			echo "  - $path"
		done
		echo
		echo "Install the official templates:"
		echo "  mkdir -p \"$TEMPLATES_DIR\""
		echo "  curl -fL '$TEMPLATES_URL' -o /tmp/godot-export-templates.tpz"
		echo "  unzip -j -o /tmp/godot-export-templates.tpz 'templates/*' -d \"$TEMPLATES_DIR\""
	} >&2
	exit 1
fi

STAGING_DIR="$DIST_DIR/.staging"
cleanup() {
	if [[ "$KEEP_STAGING" -eq 0 ]]; then
		rm -rf "$STAGING_DIR"
	fi
}
trap cleanup EXIT

rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR" "$DIST_DIR/logs"

echo "==> Godot FPV Fixed-Wing Simulator v$VERSION ($GODOT_VERSION_RAW)"
echo "    Targets: ${SELECTED[*]}"
echo "    Templates: $TEMPLATES_DIR"

if [[ "$RUN_TESTS" -eq 1 ]]; then
	echo "==> Running headless test suite"
	tests_log="$DIST_DIR/logs/headless-tests.log"
	if ! (cd "$ROOT_DIR" && GODOT_BIN="$GODOT_BIN" ./tests/run_headless.sh) >"$tests_log" 2>&1; then
		echo "Headless tests failed. Last log lines:" >&2
		tail -n 80 "$tests_log" >&2
		exit 1
	fi
	echo "    Passed (log: $tests_log)"
else
	echo "==> Skipping headless tests (--skip-tests)"
fi

for target in "${SELECTED[@]}"; do
	preset="$(preset_for "$target")"
	binary_name="$(binary_for "$target")"
	bundle_name="$APP_SLUG-$VERSION-$(platform_tag_for "$target")"
	stage_dir="$STAGING_DIR/$bundle_name"
	export_log="$DIST_DIR/logs/export-$target.log"
	archive_path="$DIST_DIR/$bundle_name.zip"

	echo "==> Exporting '$preset' release ($target)"
	mkdir -p "$stage_dir"
	if ! "$GODOT_BIN" --headless --path "$ROOT_DIR" --export-release "$preset" "$stage_dir/$binary_name" >"$export_log" 2>&1; then
		echo "Export failed. Last log lines:" >&2
		tail -n 80 "$export_log" >&2
		exit 1
	fi
	[[ -s "$stage_dir/$binary_name" ]] || die "Export did not produce $stage_dir/$binary_name (see $export_log)"

	sed "s/@VERSION@/$VERSION/g" "$ROOT_DIR/packaging/README.txt" >"$stage_dir/README.txt"
	cp "$ROOT_DIR/packaging/GODOT_LICENSE.txt" "$stage_dir/GODOT_LICENSE.txt"
	if [[ "$target" == "linux" ]]; then
		chmod 755 "$stage_dir/$binary_name"
	else
		chmod 644 "$stage_dir/$binary_name"
	fi

	rm -f "$archive_path"
	(cd "$STAGING_DIR" && zip -q -r -X -6 "$archive_path" "$bundle_name")
	unzip -tq "$archive_path" >/dev/null || die "Archive integrity check failed: $archive_path"
	echo "    Packaged $(basename "$archive_path")"

	if [[ "$target" == "linux" ]]; then
		echo "==> Smoke-testing packaged Linux build (headless startup, 10 frames)"
		smoke_dir="$STAGING_DIR/smoke-linux"
		smoke_log="$DIST_DIR/logs/smoke-linux.log"
		rm -rf "$smoke_dir"
		mkdir -p "$smoke_dir"
		unzip -q "$archive_path" -d "$smoke_dir"
		smoke_binary="$smoke_dir/$bundle_name/$binary_name"
		set +e
		XDG_DATA_HOME="$smoke_dir/xdg-data" XDG_CONFIG_HOME="$smoke_dir/xdg-config" \
			timeout 60s "$smoke_binary" --headless --audio-driver Dummy --quit-after 10 >"$smoke_log" 2>&1
		smoke_status=$?
		set -e
		if [[ "$smoke_status" -ne 0 ]]; then
			echo "Smoke test failed (exit $smoke_status). Log:" >&2
			tail -n 80 "$smoke_log" >&2
			exit 1
		fi
		if grep -nE '^(SCRIPT ERROR|ERROR):' "$smoke_log" >/dev/null 2>&1; then
			echo "Smoke test logged engine/script errors:" >&2
			grep -nE '^(SCRIPT ERROR|ERROR):' "$smoke_log" >&2
			exit 1
		fi
		echo "    Passed (log: $smoke_log)"
	fi

	if grep -nE '^(SCRIPT ERROR|ERROR):' "$export_log" >/dev/null 2>&1; then
		echo "WARNING: Export log contains error lines; inspect $export_log" >&2
	fi
done

shopt -s nullglob
archive_paths=("$DIST_DIR/$APP_SLUG"-*.zip)
shopt -u nullglob
((${#archive_paths[@]} > 0)) || die "No archives were produced"
(
	cd "$DIST_DIR"
	sha256sum "${archive_paths[@]##*/}" >SHA256SUMS.txt
)

echo
echo "Distributables ready in $DIST_DIR:"
for archive in "${archive_paths[@]}"; do
	size="$(du -h "$archive" | cut -f1)"
	echo "  $(basename "$archive")  ($size)"
done
echo "  SHA256SUMS.txt"
