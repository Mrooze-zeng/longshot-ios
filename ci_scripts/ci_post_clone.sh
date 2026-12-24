#!/bin/sh
set -e

cd "$CI_PRIMARY_REPOSITORY_PATH"

# 1. Auto-set CFBundleVersion (and CURRENT_PROJECT_VERSION) to Asia/Shanghai YYYYMMDDHHmm
#    Writing directly into all 3 Info.plist files prevents Xcode Cloud from overriding with CI_BUILD_NUMBER.
BUILD_TIMESTAMP=$(TZ=Asia/Shanghai date +%Y%m%d%H%M)
echo "Setting build number (CFBundleVersion) to $BUILD_TIMESTAMP"
python3 - "$BUILD_TIMESTAMP" <<'PY'
import re
import sys
from pathlib import Path

ts = sys.argv[1]
project_yml = Path("project.yml")
if project_yml.exists():
    text = project_yml.read_text(encoding="utf-8")
    text = re.sub(
        r'CURRENT_PROJECT_VERSION:\s*"[^"]*"',
        f'CURRENT_PROJECT_VERSION: "{ts}"',
        text,
        count=1,
    )
    project_yml.write_text(text, encoding="utf-8")

for plist in [
    Path("Config/LongShotApp-Info.plist"),
    Path("Config/LongShotBroadcastExtension-Info.plist"),
    Path("Config/LongShotControlExtension-Info.plist"),
]:
    if not plist.exists():
        continue
    text = plist.read_text(encoding="utf-8")
    text = re.sub(
        r'(<key>CFBundleVersion</key>\s*<string>)[^<]*(</string>)',
        rf'\g<1>{ts}\g<2>',
        text,
        count=1,
    )
    plist.write_text(text, encoding="utf-8")
print("Updated CFBundleVersion in all 3 Info.plist files.")
PY

# 2. Inject signing Team ID & Bundle ID / App Group from Xcode Cloud Environment Variables (never logged)
if [ -n "$APPLE_TEAM_ID" ] || [ -n "$APP_BUNDLE_ID" ] || [ -n "$APP_GROUP_ID" ]; then
  echo "Applying Xcode Cloud signing overrides from environment variables..."
  python3 - <<'PY'
import os
from pathlib import Path

team_id = os.environ.get("APPLE_TEAM_ID", "").strip()
bundle_id = os.environ.get("APP_BUNDLE_ID", "").strip()
group_id = os.environ.get("APP_GROUP_ID", "").strip()

if bundle_id and not group_id:
    group_id = f"group.{bundle_id}"

project_yml = Path("project.yml")
if team_id and project_yml.exists():
    text = project_yml.read_text(encoding="utf-8")
    text = text.replace('DEVELOPMENT_TEAM: ""', f'DEVELOPMENT_TEAM: "{team_id}"')
    project_yml.write_text(text, encoding="utf-8")
    print("Injected DEVELOPMENT_TEAM from APPLE_TEAM_ID.")

target_files = [
    Path("project.yml"),
    Path("Config/LongShotApp-Info.plist"),
    Path("Config/LongShotApp.entitlements"),
    Path("Config/LongShotBroadcastExtension.entitlements"),
    Path("Config/LongShotControlExtension.entitlements"),
    Path("Shared/Core/AppConstants.swift"),
    Path("LongShotControlExtension/LongShotControlBundle.swift"),
]

if bundle_id:
    prefix = bundle_id.rsplit(".", 1)[0] if "." in bundle_id else bundle_id
    for path in target_files:
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        if path.name == "project.yml":
            text = text.replace("bundleIdPrefix: com.example", f"bundleIdPrefix: {prefix}")
        if group_id:
            text = text.replace("group.com.example.longshot", group_id)
        text = text.replace("com.example.longshot", bundle_id)
        path.write_text(text, encoding="utf-8")
    print("Injected Bundle ID and App Group overrides.")
elif group_id:
    for path in target_files:
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        text = text.replace("group.com.example.longshot", group_id)
        path.write_text(text, encoding="utf-8")
    print("Injected App Group override.")
PY
fi

# 2. Ensure XcodeGen is available
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "Installing XcodeGen..."
  HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen
fi

# 3. Generate LongShot.xcodeproj
echo "Generating LongShot.xcodeproj with XcodeGen..."
xcodegen generate

echo "LongShot.xcodeproj generated successfully."
