#!/bin/zsh
# Builds ClaudeUsage.app (menu-bar only, no Dock icon). Usage: ./build.sh [--install]
set -e
cd "$(dirname "$0")"
swift build -c release --arch arm64 --arch x86_64
APP=ClaudeUsage.app
rm -rf $APP; mkdir -p $APP/Contents/MacOS
cp "$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/ClaudeUsage" $APP/Contents/MacOS/
cat > $APP/Contents/Info.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>ClaudeUsage</string>
<key>CFBundleIdentifier</key><string>local.claude-usage</string>
<key>CFBundleExecutable</key><string>ClaudeUsage</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PL
codesign --force --sign - $APP
[[ "$1" == "--install" ]] && { rm -rf /Applications/$APP; cp -R $APP /Applications/; echo "Installed to /Applications"; }
[[ "$1" == "--zip" ]] && { rm -f ClaudeUsage.zip; ditto -c -k --keepParent $APP ClaudeUsage.zip; echo "Created ClaudeUsage.zip"; }
echo "Built $APP"
