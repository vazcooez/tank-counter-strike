#!/bin/bash
# Builds the Windows game, its installer and the Linux server into dist/.
# GODOT = path to Godot 4.8 with export templates. The installer needs makensis (package nsis).
set -euo pipefail
cd "$(dirname "$0")"; G=${GODOT:-godot}
# the game shows its version in the menu; put the source file back afterwards
P=game/project.godot; OLD=$(mktemp); cp $P "$OLD"; trap 'cp "$OLD" $P; rm -f "$OLD"' EXIT
sed -i "s|^config/version=.*|config/version=\"${VERSION:-0.0.0}\"|" $P
rm -rf dist build; mkdir -p dist build/windows build/server; touch build/.gdignore
"$G" --headless --path game --import
"$G" --headless --path game --export-release "Windows" "$PWD/build/windows/TankCounterStrike.exe"
"$G" --headless --path game --export-release "Linux Server" "$PWD/build/server/tank-server.x86_64"
printf '@echo off\r\nrem Starts a server on this PC. Its settings are in server.cfg, written here at the first start.\r\nTankCounterStrike.console.exe --headless -- --server\r\npause\r\n' > "build/windows/Start server.bat"
cp HOW_TO_PLAY.txt build/windows/; cp HOW_TO_PLAY.txt build/server/
(cd build/windows && zip -qr ../../dist/TankCounterStrike-Windows.zip .)
(cd build/server && zip -qr ../../dist/TankServer-Linux.zip .)
makensis -V2 -DVERSION="${VERSION:-dev}" installer.nsi
ls -l dist
