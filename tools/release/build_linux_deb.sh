#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"
BUNDLE="$ROOT/build/linux/x64/release/bundle"
OUTPUT_DIR="$ROOT/outputs"

usage() {
  cat <<'EOF'
Usage: tools/release/build_linux_deb.sh [options]

Package an existing Flutter Linux release bundle as a Debian package.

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

for command in dpkg dpkg-deb desktop-file-validate; do
  command -v "$command" >/dev/null 2>&1 || fail "required command not found: $command"
done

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
deb_version="${asset_version/-/\~}-1"
architecture="$(dpkg --print-architecture)"
[[ "$architecture" == "amd64" ]] || fail "only amd64 is supported, got: $architecture"

mkdir -p "$OUTPUT_DIR" "$ROOT/build"
work_dir="$(mktemp -d "$ROOT/build/linux-deb.XXXXXX")"
trap 'rm -rf -- "$work_dir"' EXIT

package_root="$work_dir/package"
install_dir="$package_root/opt/lancloud"
applications_dir="$package_root/usr/share/applications"
png_dir="$package_root/usr/share/icons/hicolor/192x192/apps"
svg_dir="$package_root/usr/share/icons/hicolor/scalable/apps"
polkit_actions_dir="$package_root/usr/share/polkit-1/actions"

mkdir -p \
  "$install_dir" \
  "$package_root/usr/bin" \
  "$applications_dir" \
  "$png_dir" \
  "$svg_dir" \
  "$polkit_actions_dir" \
  "$package_root/usr/share/doc/lancloud" \
  "$package_root/DEBIAN"

install -m 0755 "$BUNDLE/lancloud" "$install_dir/lancloud"
cp -a "$BUNDLE/lib" "$install_dir/lib"
cp -a "$BUNDLE/data" "$install_dir/data"
install -m 0644 "$png_source" "$png_dir/com.lancloud.lancloud.png"
install -m 0644 "$svg_source" "$svg_dir/com.lancloud.lancloud.svg"
install -m 0644 "$polkit_source" \
  "$polkit_actions_dir/com.lancloud.lancloud.policy"
install -m 0644 "$ROOT/LICENSE" "$package_root/usr/share/doc/lancloud/copyright"

sed \
  's|^Exec=.*|Exec=/usr/bin/lancloud %F|' \
  "$desktop_source" >"$applications_dir/com.lancloud.lancloud.desktop"
chmod 0644 "$applications_dir/com.lancloud.lancloud.desktop"

cat >"$package_root/usr/bin/lancloud" <<'EOF'
#!/bin/sh
exec /opt/lancloud/lancloud "$@"
EOF
chmod 0755 "$package_root/usr/bin/lancloud"

cat >"$package_root/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
fi
exit 0
EOF

cat >"$package_root/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
fi
exit 0
EOF
chmod 0755 "$package_root/DEBIAN/postinst" "$package_root/DEBIAN/postrm"

find "$package_root" -type d -exec chmod 0755 {} +
find "$package_root" -type f -exec chmod 0644 {} +
chmod 0755 \
  "$install_dir/lancloud" \
  "$package_root/usr/bin/lancloud" \
  "$package_root/DEBIAN/postinst" \
  "$package_root/DEBIAN/postrm"

installed_size="$(du -sk "$package_root" | awk '{print $1}')"
cat >"$package_root/DEBIAN/control" <<EOF
Package: lancloud
Version: $deb_version
Architecture: $architecture
Maintainer: Tgaisen <lancloud_feedback@outlook.com>
Installed-Size: $installed_size
Depends: libc6, libgcc-s1, libstdc++6, libgtk-3-0t64 | libgtk-3-0, libwebkit2gtk-4.1-0, libsecret-1-0, libpolkit-gobject-1-0, polkitd, libsqlite3-0
Recommends: gnome-keyring | kwalletmanager, xdg-desktop-portal
Section: net
Priority: optional
Homepage: https://github.com/Tgaisen/LanCloud
Description: LanCloud third-party client
 A cross-platform third-party client for the LanZou cloud drive.
EOF

package_name="LanCloud_linux_${asset_version}_${architecture}.deb"
package_path="$OUTPUT_DIR/$package_name"
rm -f -- "$package_path"
dpkg-deb --root-owner-group --build "$package_root" "$package_path" >/dev/null

extract_dir="$work_dir/extract"
mkdir -p "$extract_dir"
dpkg-deb --extract "$package_path" "$extract_dir" >/dev/null

installed_executable="$extract_dir/opt/lancloud/lancloud"
installed_wrapper="$extract_dir/usr/bin/lancloud"
installed_desktop="$extract_dir/usr/share/applications/com.lancloud.lancloud.desktop"
installed_policy="$extract_dir/usr/share/polkit-1/actions/com.lancloud.lancloud.policy"
[[ -x "$installed_executable" ]] || fail "packaged executable is not executable"
[[ -x "$installed_wrapper" ]] || fail "packaged wrapper is not executable"
[[ -f "$installed_policy" ]] || fail "packaged Polkit policy is missing"
desktop-file-validate "$installed_desktop"
grep -Fqx 'Exec=/usr/bin/lancloud %F' "$installed_desktop" ||
  fail "packaged desktop Exec is incorrect"

rm -rf -- "$extract_dir"
printf 'package=%s\n' "$package_path"
dpkg-deb --field "$package_path" Package Version Architecture Installed-Size
