; ─────────────────────────────────────────────────────────────
;  거상 트리오 설치 프로그램 (NSIS 3, 유니코드)
;  빌드 (저장소 build 폴더에서):
;    python make_patch.py .. 1.6.1      ← patch.json 갱신
;    makensis -DVERSION=1.6.1 GersangTrio.nsi
;  실행 인수
; 업데이트는 보통 프로그램이 바뀐 파일만 패치(patch.json). 설치 파일은 처음 설치·큰 변경 때만 사용
;    /UPDATE   프로그램의 업데이트 알림에서 실행됨 → 설정 질문·폴더 선택 생략
;    /D=경로   설치 폴더 지정 (반드시 마지막 인수, 따옴표 없이)
; ─────────────────────────────────────────────────────────────
Unicode true
ManifestDPIAware true
RequestExecutionLevel admin
SetCompressor /SOLID lzma

!ifndef SRC
  !define SRC ".."   ; 저장소 루트 (build 폴더 기준)
!endif
!ifndef VERSION
  !define VERSION "0.0.0"
!endif
!define APPNAME   "거상 트리오"
!define APPKEY    "GersangTrio"
!define UNINSTKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPKEY}"
!define PSEXE     "$WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
; 실행 중인 거상 트리오(PowerShell) 종료 명령 (Base64 UTF-16)
!define KILLCMD   "RwBlAHQALQBDAGkAbQBJAG4AcwB0AGEAbgBjAGUAIABXAGkAbgAzADIAXwBQAHIAbwBjAGUAcwBzACAALQBGAGkAbAB0AGUAcgAgACIATgBhAG0AZQA9ACcAcABvAHcAZQByAHMAaABlAGwAbAAuAGUAeABlACcAIgAgAHwAIABXAGgAZQByAGUALQBPAGIAagBlAGMAdAAgAHsAIAAkAF8ALgBDAG8AbQBtAGEAbgBkAEwAaQBuAGUAIAAtAGwAaQBrAGUAIAAnACoARwBlAHIAcwBhAG4AZwBUAHIAaQBvAC4AcABzADEAKgAnACAAfQAgAHwAIABGAG8AcgBFAGEAYwBoAC0ATwBiAGoAZQBjAHQAIAB7ACAAUwB0AG8AcAAtAFAAcgBvAGMAZQBzAHMAIAAtAEkAZAAgACQAXwAuAFAAcgBvAGMAZQBzAHMASQBkACAALQBGAG8AcgBjAGUAIAB9AA=="

Name "${APPNAME} ${VERSION}"
Caption "${APPNAME} ${VERSION}"
OutFile "GersangTrio_Setup.exe"
InstallDir "$LOCALAPPDATA\${APPKEY}"
InstallDirRegKey HKCU "Software\${APPKEY}" "InstallDir"
BrandingText "${APPNAME} ${VERSION}"
ShowInstDetails nevershow
ShowUninstDetails nevershow

VIProductVersion "${VERSION}.0"
VIAddVersionKey /LANG=1042 "ProductName" "${APPNAME}"
VIAddVersionKey /LANG=1042 "FileDescription" "${APPNAME} 설치 프로그램"
VIAddVersionKey /LANG=1042 "ProductVersion" "${VERSION}"
VIAddVersionKey /LANG=1042 "FileVersion" "${VERSION}"
VIAddVersionKey /LANG=1042 "LegalCopyright" "개인용"

!include "MUI2.nsh"
!include "FileFunc.nsh"
!include "LogicLib.nsh"

!define MUI_ICON   "${SRC}/app/trio.ico"
!define MUI_UNICON "${SRC}/app/trio.ico"
!define MUI_ABORTWARNING

Var IsUpdate

!define MUI_PAGE_CUSTOMFUNCTION_PRE SkipIfUpdate
!insertmacro MUI_PAGE_WELCOME
!define MUI_PAGE_CUSTOMFUNCTION_PRE SkipIfUpdate
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "${APPNAME} 실행"
!define MUI_FINISHPAGE_RUN_FUNCTION LaunchApp
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "Korean"

Function SkipIfUpdate
  ${If} $IsUpdate == 1
    Abort
  ${EndIf}
FunctionEnd

Function LaunchApp
  Exec '"${PSEXE}" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "$INSTDIR\app\GersangTrio.ps1"'
FunctionEnd

Function .onInit
  StrCpy $IsUpdate 0
  ${GetParameters} $R0
  ClearErrors
  ${GetOptions} $R0 "/UPDATE" $R1
  ${IfNot} ${Errors}
    StrCpy $IsUpdate 1
  ${EndIf}
  ; 처음 설치이고 폴더를 따로 지정하지 않았으면 : 거상이 D:\AKInteractive 에 있으면 그 옆에 설치
  ReadRegStr $R2 HKCU "Software\${APPKEY}" "InstallDir"
  ClearErrors
  ${GetOptions} $R0 "/D=" $R1
  ${If} ${Errors}
  ${AndIf} $R2 == ""
    ${If} ${FileExists} "D:\AKInteractive\${APPKEY}\app\GersangTrio.ps1"
      StrCpy $INSTDIR "D:\AKInteractive\${APPKEY}"
    ${ElseIf} ${FileExists} "D:\AKInteractive\*.*"
      StrCpy $INSTDIR "D:\AKInteractive\${APPKEY}"
    ${EndIf}
  ${EndIf}
FunctionEnd

Section "Install"
  SetShellVarContext current
  ; 실행 중인 거상 트리오 종료
  nsExec::Exec '"${PSEXE}" -NoProfile -ExecutionPolicy Bypass -EncodedCommand ${KILLCMD}'
  Pop $0
  Sleep 500

  ; 기존 설정 처리 (업데이트 모드에서는 묻지 않고 그대로 사용)
  ${If} $IsUpdate != 1
    ${If} ${FileExists} "$INSTDIR\data\settings.json"
      MessageBox MB_YESNO|MB_ICONQUESTION "기존 거상 트리오 설정(계정·비밀번호·클라 경로·프리셋)이 있습니다.$\r$\n그대로 불러와 사용할까요?$\r$\n$\r$\n[예] 기존 설정 그대로 사용$\r$\n[아니오] 새로 시작 (기존 설정은 data 폴더에 settings_backup_날짜.json 으로 보관)" IDYES keep
        ${GetTime} "" "L" $1 $2 $3 $4 $5 $6 $7
        StrCpy $8 "$3$2$1_$5$6$7"
        Rename "$INSTDIR\data\settings.json" "$INSTDIR\data\settings_backup_$8.json"
        MessageBox MB_OK|MB_ICONINFORMATION "기존 설정을 settings_backup_$8.json 으로 보관했습니다."
      keep:
    ${Else}
      ; 문서 폴더에 저장해 둔 설정(.trio) 또는 거상스테이션 설정 가져오기
      FindFirst $1 $2 "$DOCUMENTS\*.trio"
      FindClose $1
      ${If} $2 != ""
        MessageBox MB_YESNO|MB_ICONQUESTION "문서 폴더에 저장해 둔 거상 트리오 설정 파일이 있습니다.$\r$\n$2$\r$\n$\r$\n이 설정을 불러와 사용할까요? (처음 실행할 때 백업 비밀번호를 물어봅니다)" IDNO trio_no
          CreateDirectory "$INSTDIR\data"
          FileOpen $3 "$INSTDIR\data\import_trio.txt" w
          FileWrite $3 "$DOCUMENTS\$2"
          FileClose $3
          Goto import_done
        trio_no:
      ${EndIf}
      StrCpy $4 ""
      ${If} ${FileExists} "D:\AKInteractive\GersangStationMini\GersangStation.dll.config"
        StrCpy $4 "D:\AKInteractive\GersangStationMini\GersangStation.dll.config"
      ${ElseIf} ${FileExists} "$INSTDIR\..\GersangStationMini\GersangStation.dll.config"
        StrCpy $4 "$INSTDIR\..\GersangStationMini\GersangStation.dll.config"
      ${ElseIf} ${FileExists} "$INSTDIR\..\GersangStation\GersangStation.dll.config"
        StrCpy $4 "$INSTDIR\..\GersangStation\GersangStation.dll.config"
      ${EndIf}
      ${If} $4 != ""
        MessageBox MB_YESNO|MB_ICONQUESTION "거상스테이션 설정이 있습니다.$\r$\n계정·클라 경로·프리셋을 그대로 불러와 사용할까요?" IDNO import_done
          CreateDirectory "$INSTDIR\data"
          FileOpen $3 "$INSTDIR\data\import_station.txt" w
          FileWrite $3 "$4"
          FileClose $3
      ${EndIf}
      import_done:
    ${EndIf}
  ${EndIf}

  ; 프로그램 파일 (예전 업데이트 방식의 잔여 파일 정리)
  Delete "$INSTDIR\.gitignore"
  Delete "$INSTDIR\README.md"
  Delete "$INSTDIR\거상트리오 실행.bat"
  Delete "$INSTDIR\data\update_pending.txt"
  RMDir /r "$INSTDIR\data\patch_tmp"
  Delete "$INSTDIR\app\changelog.txt"
  Delete "$INSTDIR\data\update.zip"
  RMDir /r "$INSTDIR\data\update_tmp"

  SetOutPath "$INSTDIR"
  File "${SRC}/사용설명.txt"
  SetOutPath "$INSTDIR\app"
  File "${SRC}/app/GersangTrio.ps1"
  File "${SRC}/app/patch-worker.ps1"
  File "${SRC}/app/ui.html"
  File "${SRC}/app/version.txt"
  File "${SRC}/app/trio.ico"
  File "${SRC}/app/update.json"
  SetOutPath "$INSTDIR\app\fonts"
  File "${SRC}/app/fonts/*.*"

  ; 바로가기
  SetOutPath "$INSTDIR"
  CreateShortcut "$DESKTOP\${APPNAME}.lnk" "${PSEXE}" '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "$INSTDIR\app\GersangTrio.ps1"' "$INSTDIR\app\trio.ico" 0 SW_SHOWMINIMIZED "" "${APPNAME} - 3계정 한 번에 접속"
  CreateDirectory "$SMPROGRAMS\${APPNAME}"
  CreateShortcut "$SMPROGRAMS\${APPNAME}\${APPNAME}.lnk" "${PSEXE}" '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "$INSTDIR\app\GersangTrio.ps1"' "$INSTDIR\app\trio.ico" 0 SW_SHOWMINIMIZED "" "${APPNAME} - 3계정 한 번에 접속"
  CreateShortcut "$SMPROGRAMS\${APPNAME}\${APPNAME} 제거.lnk" "$INSTDIR\uninstall.exe"

  ; 제거 정보
  WriteUninstaller "$INSTDIR\uninstall.exe"
  WriteRegStr HKCU "Software\${APPKEY}" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\${APPKEY}" "Version" "${VERSION}"
  WriteRegStr HKCU "${UNINSTKEY}" "DisplayName" "${APPNAME}"
  WriteRegStr HKCU "${UNINSTKEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINSTKEY}" "DisplayIcon" "$INSTDIR\app\trio.ico"
  WriteRegStr HKCU "${UNINSTKEY}" "Publisher" "개인용"
  WriteRegStr HKCU "${UNINSTKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINSTKEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegDWORD HKCU "${UNINSTKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINSTKEY}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  nsExec::Exec '"${PSEXE}" -NoProfile -ExecutionPolicy Bypass -EncodedCommand ${KILLCMD}'
  Pop $0
  Sleep 500
  Delete "$DESKTOP\${APPNAME}.lnk"
  RMDir /r "$SMPROGRAMS\${APPNAME}"
  RMDir /r "$INSTDIR\app"
  Delete "$INSTDIR\거상트리오 실행.bat"
  Delete "$INSTDIR\사용설명.txt"
  Delete "$INSTDIR\.gitignore"
  Delete "$INSTDIR\uninstall.exe"
  MessageBox MB_YESNO|MB_ICONQUESTION|MB_DEFBUTTON2 "계정·비밀번호·설정이 들어 있는 data 폴더도 삭제할까요?$\r$\n$\r$\n[아니오]를 누르면 남겨두어 다시 설치할 때 그대로 쓸 수 있습니다." IDNO keepdata
    RMDir /r "$INSTDIR\data"
  keepdata:
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "${UNINSTKEY}"
  DeleteRegKey HKCU "Software\${APPKEY}"
SectionEnd
