!include "MUI2.nsh"

Name "LocoShare"
OutFile "..\..\dist\LocoShare-Setup-x64.exe"
InstallDir "$PROGRAMFILES64\Narotech India\LocoShare"
InstallDirRegKey HKCU "Software\Narotech India\LocoShare" ""
RequestExecutionLevel admin
Unicode True

!define MUI_ICON "..\..\app\windows\runner\resources\app_icon.ico"
!define MUI_UNICON "..\..\app\windows\runner\resources\app_icon.ico"
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_RUN "explorer.exe"
!define MUI_FINISHPAGE_RUN_PARAMETERS "$INSTDIR\LocoShare.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Launch LocoShare"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

Section "LocoShare Application (Required)" SecMain
  SectionIn RO
  SetOutPath "$INSTDIR"
  File /r "..\..\app\build\windows\x64\runner\Release\*.*"

  WriteRegStr HKCU "Software\Narotech India\LocoShare" "" $INSTDIR
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LocoShare" "DisplayName" "LocoShare"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LocoShare" "Publisher" "Narotech India"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LocoShare" "DisplayVersion" "26.11.12.1"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LocoShare" "DisplayIcon" "$INSTDIR\LocoShare.exe"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LocoShare" "UninstallString" "$\"$INSTDIR\Uninstall.exe$\""

  WriteUninstaller "$INSTDIR\Uninstall.exe"

  CreateDirectory "$SMPROGRAMS\LocoShare"
  CreateShortcut "$SMPROGRAMS\LocoShare\LocoShare.lnk" "$INSTDIR\LocoShare.exe" "" "$INSTDIR\LocoShare.exe" 0
  CreateShortcut "$SMPROGRAMS\LocoShare\Uninstall LocoShare.lnk" "$INSTDIR\Uninstall.exe"
SectionEnd

Section "Desktop Shortcut" SecDesktop
  CreateShortcut "$DESKTOP\LocoShare.lnk" "$INSTDIR\LocoShare.exe" "" "$INSTDIR\LocoShare.exe" 0
SectionEnd

Section "Uninstall"
  Delete "$DESKTOP\LocoShare.lnk"
  Delete "$SMPROGRAMS\LocoShare\LocoShare.lnk"
  Delete "$SMPROGRAMS\LocoShare\Uninstall LocoShare.lnk"
  RMDir "$SMPROGRAMS\LocoShare"
  RMDir /r "$INSTDIR"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\LocoShare"
  DeleteRegKey HKCU "Software\Narotech India\LocoShare"
SectionEnd
