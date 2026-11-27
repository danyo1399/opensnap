#!/usr/bin/env bash
# Prints a line-coverage report for OpenSnapKit (macOS). Run after
# `swift test --enable-code-coverage --package-path Packages/OpenSnapKit`.
# Appends a Markdown table to $GITHUB_STEP_SUMMARY when running in GitHub Actions.
set -euo pipefail

package="$(cd "$(dirname "${BASH_SOURCE[0]}")/../Packages/OpenSnapKit" && pwd)"
bin_dir="$(swift build --package-path "$package" --show-bin-path)"
profdata="$bin_dir/codecov/default.profdata"
binary="$bin_dir/OpenSnapKitPackageTests.xctest/Contents/MacOS/OpenSnapKitPackageTests"
[[ -f "$profdata" && -f "$binary" ]] || { echo "No coverage data; run swift test --enable-code-coverage first." >&2; exit 1; }

ignore='(/Tests/|/\.build/|/checkouts/)'
report="$(xcrun llvm-cov report "$binary" -instr-profile "$profdata" -ignore-filename-regex="$ignore")"
echo "$report"

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "### OpenSnapKit line coverage"
    echo
    echo "| File | Lines | Covered |"
    echo "|---|---:|---:|"
    echo "$report" | awk -v root="$package/Sources/" '
      $1 ~ /\.swift$/ { file=$1; sub(root, "", file); printf "| %s | %s | %s |\n", file, $8, $10 }
      $1 == "TOTAL"   { printf "| **Total** | %s | **%s** |\n", $8, $10 }'
  } >> "$GITHUB_STEP_SUMMARY"
fi
