#!/bin/bash
# Packs the Linux build into dist/: a .deb, and an archive for everything else.
# With an APK as the first argument, KarlShare can give itself to Android phones.
set -euo pipefail
cd "$(dirname "$0")/../.."
bundle=build/linux/x64/release/bundle
version=$(sed -n 's/^version: \([0-9.]*\).*/\1/p' pubspec.yaml)
[ -n "${1:-}" ] && install -m 644 "$1" $bundle/data/KarlShare.apk
mkdir -p dist
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

mkdir -p "$work/tar"
cp -r $bundle "$work/tar/KarlShare"
tar -C "$work/tar" --owner=0 --group=0 -czf dist/karlshare-linux.tar.gz KarlShare

root="$work/deb"; id=com.karlshare.karlshare
mkdir -p "$root"/{DEBIAN,opt,usr/bin,usr/share/applications,usr/share/icons/hicolor/256x256/apps}
cp -r $bundle "$root/opt/karlshare"
ln -s /opt/karlshare/karlshare "$root/usr/bin/karlshare"
install -m 644 linux/share/$id.desktop "$root/usr/share/applications/"
install -m 644 linux/share/$id.png "$root/usr/share/icons/hicolor/256x256/apps/"
cat > "$root/DEBIAN/control" <<C
Package: karlshare
Version: $version
Architecture: amd64
Maintainer: Karlson19 <132408951+Karlson19@users.noreply.github.com>
Installed-Size: $(du -sk "$root/opt" | cut -f1)
Depends: libgtk-3-0t64 | libgtk-3-0, libstdc++6, libc6 (>= $(objdump -T $bundle/karlshare $bundle/lib/*.so | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1 | cut -d_ -f2))
Section: net
Priority: optional
Homepage: https://github.com/Karlson19/KarlShare
Description: Send files straight to devices near you
 Files of any size, at the speed of the Wi-Fi between two devices. No
 internet, no account, no cable.
C
chmod -R u=rwX,go=rX "$root"
dpkg-deb --root-owner-group -Zxz --build "$root" dist/karlshare-linux.deb
dpkg-deb -I dist/karlshare-linux.deb
ls -la dist
