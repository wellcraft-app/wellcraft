; L'indirizzo che un avviso apre: porta in primo piano WellCraft, o segna «Preso». Solo per questo utente, senza diritti di amministratore.
!macro NSIS_HOOK_POSTINSTALL
  WriteRegStr SHCTX "Software\Classes\wellcraft-desk" "" "URL:WellCraft Desk"
  WriteRegStr SHCTX "Software\Classes\wellcraft-desk" "URL Protocol" ""
  WriteRegStr SHCTX "Software\Classes\wellcraft-desk\shell\open\command" "" '"$INSTDIR\${MAINBINARYNAME}.exe" "%1"'
  ; Se uno dei nostri programmi cade, Windows non ne manda la memoria a Microsoft: dentro ci sono i dati della persona. Riguarda solo questi tre.
  WriteRegDWORD SHCTX "Software\Microsoft\Windows\Windows Error Reporting\ExcludedApplications" "${MAINBINARYNAME}.exe" 1
  WriteRegDWORD SHCTX "Software\Microsoft\Windows\Windows Error Reporting\ExcludedApplications" "wellcraft-mcp.exe" 1
  WriteRegDWORD SHCTX "Software\Microsoft\Windows\Windows Error Reporting\ExcludedApplications" "wellcraft-voce.exe" 1
!macroend
; Il server per la IA resta aperto finché Claude o un'altra app lo usa, e un programma aperto non si può né sostituire né togliere. Si riapre da solo, o riavviando quell'app.
!macro FERMA_AIUTANTI
  nsExec::Exec '"$SYSDIR\taskkill.exe" /F /IM wellcraft-mcp.exe /IM wellcraft-voce.exe'
  Pop $0
  Sleep 500
!macroend
!macro NSIS_HOOK_PREINSTALL
  !insertmacro FERMA_AIUTANTI
!macroend
!macro NSIS_HOOK_PREUNINSTALL
  !insertmacro FERMA_AIUTANTI
!macroend
!macro NSIS_HOOK_POSTUNINSTALL
  ; Le preferenze della prova (--demo): nessun dato della persona.
  RMDir /r "$LOCALAPPDATA\eu.wellcraft.windows.prova"
  ; Il modello della dettatura non è un dato della persona e pesa 190 MB: resta solo se è un aggiornamento.
  ${If} $UpdateMode <> 1
    RMDir /r "$LOCALAPPDATA\eu.wellcraft.windows\Voce"
  ${EndIf}
  ; Con un aggiornamento il programma nuovo riscrive ciò che segue.
  DeleteRegValue SHCTX "Software\Microsoft\Windows\Windows Error Reporting\ExcludedApplications" "${MAINBINARYNAME}.exe"
  DeleteRegValue SHCTX "Software\Microsoft\Windows\Windows Error Reporting\ExcludedApplications" "wellcraft-mcp.exe"
  DeleteRegValue SHCTX "Software\Microsoft\Windows\Windows Error Reporting\ExcludedApplications" "wellcraft-voce.exe"
  DeleteRegKey SHCTX "Software\Classes\wellcraft-desk"
!macroend
