#!/usr/bin/env bash
# Produces build/MarkView.zip to share with others.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build.sh
rm -f build/MarkView.zip
ditto -c -k --keepParent build/MarkView.app build/MarkView.zip
echo "Created build/MarkView.zip ($(du -h build/MarkView.zip | cut -f1))"
