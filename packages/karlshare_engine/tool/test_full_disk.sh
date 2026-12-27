#!/bin/sh
# Runs the full-disk tests on a real 100 MB disk in memory. Linux only; needs no
# root, because the disk exists only inside a private namespace. Set DART when
# `dart` is a snap, which cannot start inside one.
cd "$(dirname "$0")/.." || exit 1
disk=$(mktemp -d)
trap 'rmdir "$disk"' EXIT
unshare --user --map-current-user --keep-caps --mount sh -c "
  mount -t tmpfs -o size=100m none '$disk' &&
  KS_SMALL_DISK='$disk' '${DART:-dart}' test test/full_disk_test.dart"
