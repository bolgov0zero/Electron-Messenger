!include "FileFunc.nsh"

; Адрес сервера можно задать именем установщика: Electron_s192.168.1.2-3000.exe
; Всё, что идёт после _s, кладём в server.cfg рядом с приложением — клиент подставит
; это в поле адреса при первом запуске. Двоеточие в именах файлов Windows недопустимо,
; поэтому порт отделяется дефисом.
;
; Поиск подстроки сделан циклом, а не через StrFunc: та объявляет функцию StrLoc,
; которая не попадает в код деинсталлятора, и сборка падает на предупреждении
; «install function not referenced» (в electron-builder они трактуются как ошибки).
; Служба обновления (client/updater). Ставится только при установке «для всех» в Program Files: служба
; запускает файлы из папки приложения с правами системы, а в другие папки может писать обычный пользователь.
!define UPDATER_SERVICE "ElectronUpdater"

; Система и администраторы управляют службой, остальные вошедшие пользователи могут только запустить её
!define UPDATER_SDDL "D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;CCLCSWRPLOCRRC;;;AU)"

!macro installUpdaterService
  StrCpy $R5 ""
  StrLen $R6 "$PROGRAMFILES64\"
  StrCpy $R7 "$INSTDIR\" $R6
  ${If} $R7 == "$PROGRAMFILES64\"
    StrCpy $R5 "1"
  ${EndIf}
  StrLen $R6 "$PROGRAMFILES32\"
  StrCpy $R7 "$INSTDIR\" $R6
  ${If} $R7 == "$PROGRAMFILES32\"
    StrCpy $R5 "1"
  ${EndIf}

  ${If} $installMode == "all"
  ${AndIf} $R5 == "1"
  ${AndIf} ${FileExists} "$INSTDIR\resources\updater\electron-updater.exe"
    StrCpy $R8 "$PROGRAMFILES64\Electron Updater"
    CreateDirectory "$R8"
    ; При обновлении через службу она в это время работает: занятый файл нельзя перезаписать, но можно переименовать
    Delete "$R8\electron-updater.old"
    Rename "$R8\electron-updater.exe" "$R8\electron-updater.old"
    CopyFiles /SILENT "$INSTDIR\resources\updater\electron-updater.exe" "$R8\electron-updater.exe"

    FileOpen $R7 "$R8\version.txt" w
    FileWrite $R7 "${VERSION}"
    FileClose $R7
    FileOpen $R7 "$R8\app-dir.txt" w
    FileWriteUTF16LE /BOM $R7 "$INSTDIR"
    FileClose $R7

    ; create не сработает, если служба уже есть, — тогда настройки задаёт config
    nsExec::ExecToLog '"$SYSDIR\sc.exe" create ${UPDATER_SERVICE} binPath= "\"$R8\electron-updater.exe\"" start= demand DisplayName= "Electron Updater"'
    Pop $R9
    nsExec::ExecToLog '"$SYSDIR\sc.exe" config ${UPDATER_SERVICE} binPath= "\"$R8\electron-updater.exe\"" start= demand obj= LocalSystem'
    Pop $R9
    nsExec::ExecToLog '"$SYSDIR\sc.exe" sdset ${UPDATER_SERVICE} ${UPDATER_SDDL}'
    Pop $R9
  ${EndIf}
!macroend

; При обновлении старый деинсталлятор тоже выполняется — тогда служба остаётся
!macro customUnInstall
  ${ifNot} ${isUpdated}
    ${If} $installMode == "all"
      nsExec::ExecToLog '"$SYSDIR\sc.exe" stop ${UPDATER_SERVICE}'
      Pop $R9
      nsExec::ExecToLog '"$SYSDIR\sc.exe" delete ${UPDATER_SERVICE}'
      Pop $R9
      RMDir /r "$PROGRAMFILES64\Electron Updater"
    ${EndIf}
  ${endIf}
!macroend

!macro customInstall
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

  StrCmp $R2 "" skip_server_cfg
  FileOpen $R7 "$INSTDIR\server.cfg" w
  FileWrite $R7 "$R2"
  FileClose $R7
  skip_server_cfg:

  !insertmacro installUpdaterService

  ; Запускаем приложение от имени обычного пользователя, а не от установщика. ExecShell наследовал
  ; права установщика: после установки или обновления «для всех» (UAC) приложение оказывалось
  ; запущенным от администратора, и Windows (UIPI) не пропускала в него файлы, перетащенные
  ; из обычного Проводника. Так же запускает приложение сам electron-builder (macro StartApp).
  ;
  ; Когда ставит служба обновления (--updater-service), приложение запускает она сама в сеансах
  ; пользователей: установщик работает от имени системы, и приложение открылось бы с её правами.
  ${GetParameters} $R8
  ClearErrors
  ${GetOptions} $R8 "--updater-service" $R9
  ${If} ${Errors}
    ${StdUtils.ExecShellAsUser} $0 "$INSTDIR\Electron.exe" "open" ""
  ${EndIf}
!macroend
