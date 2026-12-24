#!/bin/sh
set -e

cd "$CI_PRIMARY_REPOSITORY_PATH"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "Installing XcodeGen..."
  HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen
fi

echo "Generating LongShot.xcodeproj with XcodeGen..."
xcodegen generate

echo "LongShot.xcodeproj generated successfully."
