@echo off
rem Publica RM-Music.apk en la laptop (doble clic o desde la terminal).
rem Permite ejecutar publicar.ps1 solo esta vez, sin cambiar la configuración de Windows.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0publicar.ps1" %*
pause
