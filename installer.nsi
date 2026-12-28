; Windows installer. Build with: makensis -DVERSION=x installer.nsi (build.sh does it). Installs for one user, so it needs no administrator.
Unicode true
!include "MUI2.nsh"
!ifndef VERSION
  !define VERSION "dev"
!endif
Name "Tank Counter-Strike"
OutFile "dist/TankCounterStrike-Setup.exe"
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\Tank Counter-Strike"
InstallDirRegKey HKCU "Software\TankCounterStrike" "Folder"
SetCompressor /SOLID lzma
!define MUI_FINISHPAGE_RUN "$INSTDIR\TankCounterStrike.exe"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
!define UNINST "Software\Microsoft\Windows\CurrentVersion\Uninstall\TankCounterStrike"

Section
  SetOutPath "$INSTDIR"
  File "build/windows/*.*"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateDirectory "$SMPROGRAMS\Tank Counter-Strike"
  CreateShortcut "$SMPROGRAMS\Tank Counter-Strike\Tank Counter-Strike.lnk" "$INSTDIR\TankCounterStrike.exe"
  CreateShortcut "$SMPROGRAMS\Tank Counter-Strike\Start a server.lnk" "$INSTDIR\Start server.bat"
  CreateShortcut "$SMPROGRAMS\Tank Counter-Strike\How to play.lnk" "$INSTDIR\HOW_TO_PLAY.txt"
  CreateShortcut "$DESKTOP\Tank Counter-Strike.lnk" "$INSTDIR\TankCounterStrike.exe"
  WriteRegStr HKCU "Software\TankCounterStrike" "Folder" "$INSTDIR"
  WriteRegStr HKCU "${UNINST}" "DisplayName" "Tank Counter-Strike"
  WriteRegStr HKCU "${UNINST}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINST}" "DisplayIcon" "$INSTDIR\TankCounterStrike.exe"
  WriteRegStr HKCU "${UNINST}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
SectionEnd

; Removes only what the installer put there. server.cfg and other files of the player stay.
Section "Uninstall"
  Delete "$INSTDIR\TankCounterStrike.exe"
  Delete "$INSTDIR\TankCounterStrike.console.exe"
  Delete "$INSTDIR\Start server.bat"
  Delete "$INSTDIR\HOW_TO_PLAY.txt"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\Tank Counter-Strike\*.lnk"
  RMDir "$SMPROGRAMS\Tank Counter-Strike"
  Delete "$DESKTOP\Tank Counter-Strike.lnk"
  DeleteRegKey HKCU "Software\TankCounterStrike"
  DeleteRegKey HKCU "${UNINST}"
SectionEnd
