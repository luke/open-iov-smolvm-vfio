#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 <path-to-libkrun-checkout> <path-to-smolvm-checkout>" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH_DIR="$SCRIPT_DIR/../patches"

LIBKRUN_DIR="$1"
SMOLVM_DIR="$2"

echo "Applying libkrun VFIO-mdev patch to $LIBKRUN_DIR..."
git -C "$LIBKRUN_DIR" apply --check "$PATCH_DIR/libkrun-vfio-mdev.patch"
git -C "$LIBKRUN_DIR" apply "$PATCH_DIR/libkrun-vfio-mdev.patch"

echo "Applying smolvm VFIO-mdev patch to $SMOLVM_DIR..."
git -C "$SMOLVM_DIR" apply --check "$PATCH_DIR/smolvm-vfio-mdev.patch"
git -C "$SMOLVM_DIR" apply "$PATCH_DIR/smolvm-vfio-mdev.patch"

echo "Done! Both patches applied cleanly."
