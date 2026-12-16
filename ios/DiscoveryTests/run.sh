#!/bin/bash
# Run after flutter pub get on a Mac with Xcode 27. No simulator or live index.
set -euo pipefail
cd "$(dirname "$0")/../.."
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
flutter=$(sed -n 's/^FLUTTER_ROOT=//p' ios/Flutter/Generated.xcconfig)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sources=("$PWD"/ios/Runner/Discovery*.swift)
plutil -lint ios/Runner.xcodeproj/project.pbxproj
swiftc -parse-as-library "${sources[@]}" ios/DiscoveryTests/Tests.swift -o "$work/tests"
"$work/tests"

# Verify Swift availability, App Shortcuts metadata, and the constraints of
# the real Runner deployment target. Compilation alone misses schema errors.
echo '["AppIntent", "AppEntity", "AppShortcutsProvider", "EntityQuery", "OpenIntent", "IndexedEntity", "TransientAppEntity"]' > "$work/protocols.json"
printf '%s\n' "${sources[@]}" > "$work/files"
printf '%s\n' "$work/Runner.swiftconstvalues" > "$work/constfiles"
xcrun swiftc -emit-module -module-name Runner -parse-as-library -whole-module-optimization \
  -emit-module-path "$work/Runner.swiftmodule" -emit-const-values-path "$work/Runner.swiftconstvalues" \
  -Xfrontend -const-gather-protocols-file -Xfrontend "$work/protocols.json" \
  -warnings-as-errors -swift-version 5 -sdk "$sdk" -target arm64-apple-ios15.0 \
  -F "$flutter/bin/cache/artifacts/engine/ios/Flutter.xcframework/ios-arm64" "${sources[@]}"
xcrun appintentsmetadataprocessor --output "$work" --module-name Runner --sdk-root "$sdk" \
  --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
  --xcode-version "$(xcodebuild -version | awk '/Build version/{ print $3 }')" \
  --platform-family iOS --deployment-target 15.0 --target-triple arm64-apple-ios15.0 \
  --source-file-list "$work/files" --swift-const-vals-list "$work/constfiles" --deployment-aware-processing
xcrun xcstringstool compile ios/Runner/Localizable.xcstrings --output-directory "$work"
strings=(ios/Runner/*.lproj/AppShortcuts.strings)
for file in "${strings[@]}"; do
  xcrun appshortcutstringsprocessor --source-file "$file" \
    --input-data-path "$work/Metadata.appintents" --platform-family iOS --deployment-target 15.0 \
    > "$work/validation"
  grep -q '"success"' "$work/validation" || { cat "$work/validation"; exit 1; }
done
python3 - "$work" <<'PY'
import json, pathlib, plistlib, sys
runner = pathlib.Path("ios/Runner")
languages = set(plistlib.loads((runner / "Info.plist").read_bytes())["CFBundleLocalizations"])
strings = json.loads((runner / "Localizable.xcstrings").read_text())["strings"]
for key, item in strings.items():
    assert set(item["localizations"]) == languages, key
for lang in languages:
    assert (runner / (lang + ".lproj") / "AppShortcuts.strings").exists(), lang
data = json.loads((pathlib.Path(sys.argv[1]) / "Metadata.appintents/extract.actionsdata").read_bytes())
assert len(data["autoShortcuts"]) == 5
for name in ["BrewAgain", "OpenCoffeeBeans", "OpenBrewDiary", "OpenFavorites"]:
    assert data["actions"][name]["authenticationPolicy"] == 2, name
for name in ["CoffeeRecipe", "BrewingMethod"]:
    assert "com.apple.appintents.entity.Indexed" in data["entities"][name]["systemProtocolMetadata"]
assistant = data["actions"]["AssistantOpenCatalogItem"]
assert assistant["visibilityMetadata"]["assistantOnly"]
assert assistant["assistantDefinedSchemas"][0]["publicIdentifier"] == "system.open"
print(f"Verified {len(data['actions'])} actions and {len(languages)} shortcut localizations")
PY
