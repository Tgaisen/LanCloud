#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"
BUNDLE="$ROOT/build/linux/x64/release/bundle"
OUTPUT_DIR="$ROOT/outputs"
SPEC_TEMPLATE="$SCRIPT_DIR/linux/lancloud.spec.in"

usage() {
  cat <<'EOF'
Usage: tools/release/build_linux_rpm.sh [options]

Package a Fedora Linux release bundle as an RPM.
Only Fedora 43/44 x86_64 is supported by this script.

Options:
  --bundle PATH       Release bundle directory
  --output-dir PATH   Output directory (default: outputs)
  -h, --help          Show this help
EOF
}

fail() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

while (($# > 0)); do
  case "$1" in
    --bundle)
      (($# >= 2)) || fail "--bundle requires a path"
      BUNDLE="$2"
      shift 2
      ;;
    --output-dir)
      (($# >= 2)) || fail "--output-dir requires a path"
      OUTPUT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      fail "unknown argument: $1"
      ;;
  esac
done

for command in rpm rpmbuild tar desktop-file-validate patchelf; do
  command -v "$command" >/dev/null 2>&1 || fail "required command not found: $command"
done

[[ -r /etc/os-release ]] || fail "/etc/os-release not found"
# shellcheck disable=SC1091
source /etc/os-release
[[ "${ID:-}" == "fedora" ]] || fail "RPM release builds must run on Fedora"
fedora_version="${VERSION_ID%%.*}"
[[ "$fedora_version" == "43" || "$fedora_version" == "44" ]] ||
  fail "supported Fedora versions are 43 and 44, got: ${VERSION_ID:-unknown}"

architecture="$(uname -m)"
[[ "$architecture" == "x86_64" ]] || fail "only x86_64 is supported, got: $architecture"

[[ -d "$BUNDLE" ]] || fail "bundle directory not found: $BUNDLE"
[[ -x "$BUNDLE/lancloud" ]] || fail "bundle executable not found: $BUNDLE/lancloud"
[[ -d "$BUNDLE/lib" ]] || fail "bundle lib directory not found"
[[ -d "$BUNDLE/data/flutter_assets" ]] || fail "Flutter assets not found"

desktop_source="$BUNDLE/share/applications/com.lancloud.lancloud.desktop"
png_source="$BUNDLE/share/icons/hicolor/192x192/apps/com.lancloud.lancloud.png"
svg_source="$BUNDLE/share/icons/hicolor/scalable/apps/com.lancloud.lancloud.svg"
polkit_source="$ROOT/linux/polkit/com.lancloud.lancloud.policy"
[[ -f "$desktop_source" ]] || fail "desktop file not found: $desktop_source"
[[ -f "$png_source" ]] || fail "PNG icon not found: $png_source"
[[ -f "$svg_source" ]] || fail "SVG icon not found: $svg_source"
[[ -f "$polkit_source" ]] || fail "Polkit policy not found: $polkit_source"

pubspec_version="$(
  sed -n 's/^version:[[:space:]]*//p' "$ROOT/pubspec.yaml" |
    head -n 1 |
    tr -d '\r'
)"
[[ "$pubspec_version" =~ ^[0-9]{2}\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?\+[0-9]+$ ]] ||
  fail "unexpected pubspec version: $pubspec_version"

asset_version="${pubspec_version%%+*}"
rpm_version="${asset_version/-/\~}"

mkdir -p "$OUTPUT_DIR" "$ROOT/build"
work_dir="$(mktemp -d "$ROOT/build/linux-rpm.XXXXXX")"
trap 'rm -rf -- "$work_dir"' EXIT

topdir="$work_dir/rpmbuild"
payload_root="$work_dir/payload/lancloud-$rpm_version"
install_dir="$payload_root/opt/lancloud"
applications_dir="$payload_root/usr/share/applications"
png_dir="$payload_root/usr/share/icons/hicolor/192x192/apps"
svg_dir="$payload_root/usr/share/icons/hicolor/scalable/apps"
polkit_actions_dir="$payload_root/usr/share/polkit-1/actions"

mkdir -p \
  "$install_dir" \
  "$payload_root/usr/bin" \
  "$applications_dir" \
  "$png_dir" \
  "$svg_dir" \
  "$polkit_actions_dir" \
  "$payload_root/usr/share/licenses/lancloud" \
  "$topdir"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS}

install -m 0755 "$BUNDLE/lancloud" "$install_dir/lancloud"
cp -a "$BUNDLE/lib" "$install_dir/lib"
cp -a "$BUNDLE/data" "$install_dir/data"
install -m 0644 "$png_source" "$png_dir/com.lancloud.lancloud.png"
install -m 0644 "$svg_source" "$svg_dir/com.lancloud.lancloud.svg"
install -m 0644 "$polkit_source" \
  "$polkit_actions_dir/com.lancloud.lancloud.policy"
install -m 0644 "$ROOT/LICENSE" "$payload_root/usr/share/licenses/lancloud/LICENSE"

sed \
  's|^Exec=.*|Exec=/usr/bin/lancloud %F|' \
  "$desktop_source" >"$applications_dir/com.lancloud.lancloud.desktop"

cat >"$payload_root/usr/bin/lancloud" <<'EOF'
#!/bin/sh
exec /opt/lancloud/lancloud "$@"
EOF

find "$payload_root" -type d -exec chmod 0755 {} +
find "$payload_root" -type f -exec chmod 0644 {} +
chmod 0755 "$install_dir/lancloud" "$payload_root/usr/bin/lancloud"

# Flutter plugins are built with an absolute RUNPATH pointing into the build
# workspace. Fedora's RPM QA rejects that path after installation.
while IFS= read -r -d '' library; do
  patchelf --set-rpath '$ORIGIN' "$library"
  rpath="$(patchelf --print-rpath "$library")"
  [[ "$rpath" == '$ORIGIN' ]] ||
    fail "failed to normalize RUNPATH: $library ($rpath)"
done < <(find "$install_dir/lib" -type f -name '*.so' -print0)

desktop-file-validate "$applications_dir/com.lancloud.lancloud.desktop"

tar \
  --owner=0 \
  --group=0 \
  -C "$work_dir/payload" \
  -czf "$topdir/SOURCES/lancloud-$rpm_version.tar.gz" \
  "lancloud-$rpm_version"

sed \
  -e "s|@VERSION@|$rpm_version|g" \
  -e "s|@ARCH@|$architecture|g" \
  "$SPEC_TEMPLATE" >"$topdir/SPECS/lancloud.spec"

rpmbuild \
  -bb \
  --target "$architecture" \
  --define "_topdir $topdir" \
  "$topdir/SPECS/lancloud.spec"

built_rpm="$(
  find "$topdir/RPMS/$architecture" \
    -maxdepth 1 \
    -type f \
    -name "lancloud-$rpm_version-*.rpm" \
    -print \
    -quit
)"
[[ -n "$built_rpm" ]] || fail "rpmbuild output not found"

package_name="LanCloud_linux_${asset_version}_${architecture}.rpm"
package_path="$OUTPUT_DIR/$package_name"
install -m 0644 "$built_rpm" "$package_path"

rpm -qp --queryformat \
  'Package: %{NAME}\nVersion: %{VERSION}\nRelease: %{RELEASE}\nArchitecture: %{ARCH}\n' \
  "$package_path"
printf 'package=%s\n' "$package_path"
rpm -qpl "$package_path" | grep -Fqx '/opt/lancloud/lancloud'
rpm -qpl "$package_path" | grep -Fqx '/usr/bin/lancloud'
rpm -qpl "$package_path" | grep -Fqx '/usr/share/applications/com.lancloud.lancloud.desktop'
rpm -qpl "$package_path" |
  grep -Fqx '/usr/share/polkit-1/actions/com.lancloud.lancloud.policy'
