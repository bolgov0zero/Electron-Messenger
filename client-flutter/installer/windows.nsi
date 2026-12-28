; Установщик клиента на Flutter — прямая замена установщика Electron (electron-builder, client/package.json):
; тот же ключ в реестре, та же папка и то же имя Electron.exe, поэтому обновление из прежнего клиента
; (/S) и служба обновления (/S /allusers --updater-service) переводят компьютер на новый клиент сами.
; Откат тоже работает: прежний установщик удалит этот клиент его же деинсталлятором.
;   makensis /DVERSION=4.0.0 /DSRC=<папка с файлами> /DOUT=<exe> installer\windows.nsi
Unicode true
!ifndef VERSION
  !error "нужна /DVERSION"
!endif

!define GUID "5e13c028-b152-590c-92ef-f4f1e550f27b"   ; UUID v5 от appId com.corpchat.client
!define UNKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\${GUID}"
!define APPKEY "Software\${GUID}"
!define UNINSTALLER "Uninstall Electron.exe"
!define UPDATER_SERVICE "ElectronUpdater"
; Система и администраторы управляют службой, остальные вошедшие пользователи могут только запустить её
!define UPDATER_SDDL "D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;CCLCSWRPLOCRRC;;;AU)"

Name "Electron"
OutFile "${OUT}"
SetCompressor /SOLID lzma
RequestExecutionLevel user      ; права поднимаются только для установки «для всех»
ManifestDPIAware true
BrandingText "Electron ${VERSION}"
VIProductVersion "${VERSION}.0"
VIAddVersionKey /LANG=1049 "ProductName" "Electron"
VIAddVersionKey /LANG=1049 "FileDescription" "Electron"
VIAddVersionKey /LANG=1049 "FileVersion" "${VERSION}"
VIAddVersionKey /LANG=1049 "ProductVersion" "${VERSION}"
VIAddVersionKey /LANG=1049 "LegalCopyright" "bolgov0zero"

!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!include "nsDialogs.nsh"

!define MUI_ICON "icon.ico"
!define MUI_UNICON "icon.ico"

Var Mode        ; all или current
Var Existing    ; папка уже стоящего клиента
Var HadDesktop
Var RadioAll
Var RadioCurrent

Page custom ModePage ModeLeave
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "Запустить Electron"
!define MUI_FINISHPAGE_RUN_FUNCTION Launch
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "Russian"

; Повышенные права: тот же файл запускается заново через запрос UAC
!macro Elevate FILE PARAMS
  UserInfo::GetAccountType
  Pop $0
  ${If} $0 != "Admin"
    ClearErrors
    ExecShell "runas" "${FILE}" "${PARAMS}"
    ${If} ${Errors}
      SetErrorLevel 1
    ${EndIf}
    Quit
  ${EndIf}
!macroend

Function ChooseDir
  ${If} $Mode == "all"
    ReadRegStr $Existing HKLM "${APPKEY}" "InstallLocation"
    StrCpy $1 "$PROGRAMFILES64\Electron"
  ${Else}
    ReadRegStr $Existing HKCU "${APPKEY}" "InstallLocation"
    StrCpy $1 "$LOCALAPPDATA\Programs\Electron"
  ${EndIf}
  ${If} $Existing != ""
    StrCpy $INSTDIR $Existing
  ${Else}
    StrCpy $INSTDIR $1
  ${EndIf}
FunctionEnd

Function .onInit
  SetRegView 64
  StrCpy $Mode ""
  ${GetParameters} $R0
  ClearErrors
  ${GetOptions} $R0 "/allusers" $R1
  ${IfNot} ${Errors}
    StrCpy $Mode "all"
  ${EndIf}
  ClearErrors
  ${GetOptions} $R0 "/currentuser" $R1
  ${IfNot} ${Errors}
    StrCpy $Mode "current"
  ${EndIf}
  ${If} $Mode == ""
    ReadRegStr $R2 HKLM "${APPKEY}" "InstallLocation"
    ${If} $R2 != ""
      StrCpy $Mode "all"
    ${Else}
      StrCpy $Mode "current"
    ${EndIf}
  ${EndIf}
  ; /D= задаёт папку сам и уже лежит в $INSTDIR
  ${If} $INSTDIR == ""
    Call ChooseDir
  ${EndIf}
  ReadRegStr $R2 HKLM "${APPKEY}" "InstallLocation"
  ReadRegStr $R3 HKCU "${APPKEY}" "InstallLocation"
  StrCpy $Existing "$R2$R3"
  ; Тихая установка и обновление: права нужны сразу. С окнами режим «для всех» выбирают на первой странице
  ${If} $Mode == "all"
    IfSilent 0 +2
    Goto elevate
    ${If} $Existing != ""
      Goto elevate
    ${EndIf}
  ${EndIf}
  Return
  elevate:
  !insertmacro Elevate "$EXEPATH" "/allusers $R0"
FunctionEnd

Function ModePage
  ${If} $Existing != ""
    Abort
  ${EndIf}
  !insertmacro MUI_HEADER_TEXT "Для кого установить" "Установка «для всех» позволяет обновляться без запроса прав"
  nsDialogs::Create 1018
  Pop $0
  ${NSD_CreateRadioButton} 0 10u 100% 12u "Для всех пользователей этого компьютера"
  Pop $RadioAll
  ${NSD_CreateRadioButton} 0 28u 100% 12u "Только для меня"
  Pop $RadioCurrent
  ${If} $Mode == "all"
    ${NSD_Check} $RadioAll
  ${Else}
    ${NSD_Check} $RadioCurrent
  ${EndIf}
  nsDialogs::Show
FunctionEnd

Function ModeLeave
  ${NSD_GetState} $RadioAll $0
  ${If} $0 == ${BST_CHECKED}
    StrCpy $Mode "all"
  ${Else}
    StrCpy $Mode "current"
  ${EndIf}
  Call ChooseDir
  ${If} $Mode == "all"
    !insertmacro Elevate "$EXEPATH" "/allusers"
  ${EndIf}
FunctionEnd

Function Launch
  ; Из установщика с повышенными правами приложение запускает проводник — от имени обычного пользователя,
  ; иначе в него нельзя было бы перетащить файлы
  UserInfo::GetAccountType
  Pop $0
  ${If} $0 == "Admin"
    Exec '"$WINDIR\explorer.exe" "$INSTDIR\Electron.exe"'
  ${Else}
    Exec '"$INSTDIR\Electron.exe"'
  ${EndIf}
FunctionEnd

!macro CloseApp
  nsExec::Exec `"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "Get-Process Electron -ErrorAction SilentlyContinue | Where-Object { $$_.Path -like '$INSTDIR\*' } | Stop-Process -Force"`
  Pop $0
  Sleep 700
!macroend

Section "Electron"
  SetRegView 64
  ${If} $Mode == "all"
    SetShellVarContext all
  ${Else}
    SetShellVarContext current
  ${EndIf}
  StrCpy $HadDesktop ""
  ${If} ${FileExists} "$DESKTOP\Electron.lnk"
    StrCpy $HadDesktop "1"
  ${EndIf}
  !insertmacro CloseApp
  ; Прежний клиент (Electron или этот же) убирает свои файлы; «--updated» оставляет данные и службу обновления
  ; Деинсталлятор запускается копией из временной папки (как у electron-builder): сам себя он убрать не может
  ; и тогда отменяет всё удаление
  ${If} ${FileExists} "$INSTDIR\${UNINSTALLER}"
    InitPluginsDir
    CopyFiles /SILENT "$INSTDIR\${UNINSTALLER}" "$PLUGINSDIR\old-uninstaller.exe"
    ${If} $Mode == "all"
      ExecWait '"$PLUGINSDIR\old-uninstaller.exe" /S /allusers /KEEP_APP_DATA --updated _?=$INSTDIR' $0
    ${Else}
      ExecWait '"$PLUGINSDIR\old-uninstaller.exe" /S /currentuser /KEEP_APP_DATA --updated _?=$INSTDIR' $0
    ${EndIf}
    DetailPrint "прежний деинсталлятор: код $0"
  ${EndIf}

  SetOutPath "$INSTDIR"
  File /r "${SRC}\*.*"
  WriteUninstaller "$INSTDIR\${UNINSTALLER}"

  Call ServerFromName
  Call UpdaterService

  WriteRegStr SHCTX "${APPKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr SHCTX "${APPKEY}" "KeepShortcuts" "true"
  WriteRegStr SHCTX "${APPKEY}" "ShortcutName" "Electron"
  WriteRegStr SHCTX "${UNKEY}" "DisplayName" "Electron ${VERSION}"
  WriteRegStr SHCTX "${UNKEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr SHCTX "${UNKEY}" "DisplayIcon" "$INSTDIR\Electron.exe,0"
  WriteRegStr SHCTX "${UNKEY}" "Publisher" "bolgov0zero"
  ${If} $Mode == "all"
    WriteRegStr SHCTX "${UNKEY}" "UninstallString" '"$INSTDIR\${UNINSTALLER}" /allusers'
    WriteRegStr SHCTX "${UNKEY}" "QuietUninstallString" '"$INSTDIR\${UNINSTALLER}" /allusers /S'
  ${Else}
    WriteRegStr SHCTX "${UNKEY}" "UninstallString" '"$INSTDIR\${UNINSTALLER}" /currentuser'
    WriteRegStr SHCTX "${UNKEY}" "QuietUninstallString" '"$INSTDIR\${UNINSTALLER}" /currentuser /S'
  ${EndIf}
  WriteRegDWORD SHCTX "${UNKEY}" "NoModify" 1
  WriteRegDWORD SHCTX "${UNKEY}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD SHCTX "${UNKEY}" "EstimatedSize" "$0"

  CreateShortCut "$SMPROGRAMS\Electron.lnk" "$INSTDIR\Electron.exe"
  ; Удалённый человеком ярлык на рабочем столе при обновлении не возвращаем
  ${If} $Existing == ""
  ${OrIf} $HadDesktop == "1"
    CreateShortCut "$DESKTOP\Electron.lnk" "$INSTDIR\Electron.exe"
  ${EndIf}

  ; При тихой установке приложение запускает установщик, а под службой обновления — сама служба
  IfSilent 0 done
    ${GetParameters} $R8
    ClearErrors
    ${GetOptions} $R8 "--updater-service" $R9
    ${If} ${Errors}
      Call Launch
    ${EndIf}
  done:
SectionEnd

; Electron_s192.168.1.2-3000.exe → server.cfg «192.168.1.2-3000» (как в client/build/installer.nsh)
Function ServerFromName
  ${GetFileName} "$EXEPATH" $R0
  ${GetBaseName} "$R0" $R1
  StrCpy $R2 ""
  StrLen $R3 $R1
  StrCpy $R4 0
  find_loop:
    IntCmp $R4 $R3 find_done 0 find_done
    StrCpy $R5 $R1 2 $R4
    StrCmp $R5 "_s" 0 find_next
    IntOp $R6 $R4 + 2
    StrCpy $R2 $R1 "" $R6
    Goto find_done
  find_next:
    IntOp $R4 $R4 + 1
    Goto find_loop
  find_done:
  StrCmp $R2 "" skip
  FileOpen $R7 "$INSTDIR\server.cfg" w
  FileWrite $R7 "$R2"
  FileClose $R7
  skip:
FunctionEnd

; Служба обновления: только «для всех» в Program Files — она запускает файлы из папки приложения с правами системы
Function UpdaterService
  ${If} $Mode != "all"
    Return
  ${EndIf}
  StrLen $R6 "$PROGRAMFILES64\"
  StrCpy $R7 "$INSTDIR\" $R6
  ${If} $R7 != "$PROGRAMFILES64\"
    StrLen $R6 "$PROGRAMFILES32\"
    StrCpy $R7 "$INSTDIR\" $R6
    ${If} $R7 != "$PROGRAMFILES32\"
      Return
    ${EndIf}
  ${EndIf}
  StrCpy $R8 "$PROGRAMFILES64\Electron Updater"
  ${If} ${FileExists} "$INSTDIR\resources\updater\electron-updater.exe"
    CreateDirectory "$R8"
    ; При обновлении через службу она в это время работает: занятый файл нельзя перезаписать, но можно переименовать
    Delete "$R8\electron-updater.old"
    Rename "$R8\electron-updater.exe" "$R8\electron-updater.old"
    CopyFiles /SILENT "$INSTDIR\resources\updater\electron-updater.exe" "$R8\electron-updater.exe"
    ; Эта служба умеет ставить принесённый приложением релиз (sc start … file <папка>)
    FileOpen $R7 "$R8\service-api.txt" w
    FileWrite $R7 "2"
    FileClose $R7
    nsExec::ExecToLog '"$SYSDIR\sc.exe" create ${UPDATER_SERVICE} binPath= "\"$R8\electron-updater.exe\"" start= demand DisplayName= "Electron Updater"'
    Pop $R9
    nsExec::ExecToLog '"$SYSDIR\sc.exe" config ${UPDATER_SERVICE} binPath= "\"$R8\electron-updater.exe\"" start= demand obj= LocalSystem'
    Pop $R9
    nsExec::ExecToLog '"$SYSDIR\sc.exe" sdset ${UPDATER_SERVICE} ${UPDATER_SDDL}'
    Pop $R9
  ${EndIf}
  ${If} ${FileExists} "$R8\electron-updater.exe"
    FileOpen $R7 "$R8\version.txt" w
    FileWrite $R7 "${VERSION}"
    FileClose $R7
    FileOpen $R7 "$R8\app-dir.txt" w
    FileWriteUTF16LE /BOM $R7 "$INSTDIR"
    FileClose $R7
  ${EndIf}
FunctionEnd

Function un.onInit
  SetRegView 64
  ${un.GetParameters} $R0
  StrCpy $Mode "current"
  ReadRegStr $R2 HKLM "${APPKEY}" "InstallLocation"
  ${If} $R2 == $INSTDIR
    StrCpy $Mode "all"
  ${EndIf}
  ClearErrors
  ${un.GetOptions} $R0 "/allusers" $R1
  ${IfNot} ${Errors}
    StrCpy $Mode "all"
  ${EndIf}
  ${If} $Mode == "all"
    !insertmacro Elevate "$INSTDIR\${UNINSTALLER}" "$R0"
  ${EndIf}
FunctionEnd

Section "Uninstall"
  SetRegView 64
  ${If} $Mode == "all"
    SetShellVarContext all
  ${Else}
    SetShellVarContext current
  ${EndIf}
  !insertmacro CloseApp
  ${un.GetParameters} $R0
  ClearErrors
  ${un.GetOptions} $R0 "--updated" $R1
  StrCpy $R8 "1"
  ${If} ${Errors}
    StrCpy $R8 ""
  ${EndIf}

  RMDir /r "$INSTDIR\data"
  RMDir /r "$INSTDIR\resources"
  Delete "$INSTDIR\*.dll"
  Delete "$INSTDIR\*.lib"   ; попадал в установщики до 3.99.1
  Delete "$INSTDIR\Electron.exe"
  Delete "$INSTDIR\${UNINSTALLER}"

  ${If} $R8 == ""
    Delete "$INSTDIR\server.cfg"
    RMDir "$INSTDIR"
    Delete "$SMPROGRAMS\Electron.lnk"
    Delete "$DESKTOP\Electron.lnk"
    DeleteRegKey SHCTX "${UNKEY}"
    DeleteRegKey SHCTX "${APPKEY}"
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "Electron Messenger Flutter"
    ReadRegStr $0 HKCU "Software\Classes\electron-messenger\shell\open\command" ""
    ${If} $0 == '"$INSTDIR\Electron.exe" "%1"'
      DeleteRegKey HKCU "Software\Classes\electron-messenger"
    ${EndIf}
    ${If} $Mode == "all"
      nsExec::ExecToLog '"$SYSDIR\sc.exe" stop ${UPDATER_SERVICE}'
      Pop $R9
      nsExec::ExecToLog '"$SYSDIR\sc.exe" delete ${UPDATER_SERVICE}'
      Pop $R9
      RMDir /r "$PROGRAMFILES64\Electron Updater"
    ${EndIf}
  ${EndIf}
SectionEnd
