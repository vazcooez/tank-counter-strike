#!/bin/bash
# Builds the Windows game and the Linux server into dist/. GODOT = path to Godot 4.8 with export templates.
set -euo pipefail
cd "$(dirname "$0")"; G=${GODOT:-godot}
rm -rf dist build; mkdir -p dist build/windows build/server; touch build/.gdignore
"$G" --headless --path game --import
"$G" --headless --path game --export-release "Windows" "$PWD/build/windows/TankCounterStrike.exe" & A=$!
wait $A
"$G" --headless --path game --export-release "Linux Server" "$PWD/build/server/tank-server.x86_64"
printf '@echo off\r\nrem Starts a server on this PC. Choose a map after --map, for example ruined_town or quarry.\r\nTankCounterStrike.console.exe --headless -- --server --map farmland --port 27500\r\npause\r\n' > "build/windows/Start server.bat"
cp HOW_TO_PLAY.txt build/windows/; cp HOW_TO_PLAY.txt build/server/
(cd build/windows && zip -qr ../../dist/TankCounterStrike-Windows.zip .)
(cd build/server && zip -qr ../../dist/TankServer-Linux.zip .)
ls -l dist
