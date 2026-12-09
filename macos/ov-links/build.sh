#!/bin/zsh
# Builds ~/Applications/OvLinks.app and registers it as the handler for ov:// links.
set -euo pipefail
here=${0:A:h}
app=~/Applications/OvLinks.app
mkdir -p ~/Applications
rm -rf $app
osacompile -o $app $here/OvLinks.applescript
plist=$app/Contents/Info.plist
plutil -replace CFBundleIdentifier -string com.erik-hasse.ovlinks $plist
plutil -replace CFBundleName -string OvLinks $plist
plutil -replace LSUIElement -bool true $plist
plutil -replace CFBundleURLTypes -json '[{"CFBundleURLName":"ov link","CFBundleURLSchemes":["ov"]}]' $plist
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f $app
print "built $app"
