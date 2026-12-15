# RM Music para la PC (Windows)
#
# Revisa el código, compila la app de escritorio y la instala para tu usuario
# en "%LOCALAPPDATA%\Programs\RM Music", con acceso en el menú Inicio.
#
# Uso, desde la carpeta del proyecto:
#   .\instalar-pc.ps1                 (o doble clic en instalar-pc.cmd)
#   .\instalar-pc.ps1 -SinRevisar     (se salta flutter analyze y flutter test)
#
# Para actualizarla después, se corre otra vez (cierra RM Music antes).

param(
  [string]$Destino = "$env:LOCALAPPDATA\Programs\RM Music",
  [switch]$SinRevisar
)
$ErrorActionPreference = 'Stop'

if (Get-Process -Name 'RMMusic' -ErrorAction SilentlyContinue) {
  Write-Host 'RM Music está abierta en la PC. Ciérrala y vuelve a correr este script.' -ForegroundColor Yellow
  exit 1
}

# Se compila en la carpeta real del proyecto. Desde una unidad hecha con subst
# (R:\) las herramientas de Flutter truenan con el código 255.
$proyecto = $PSScriptRoot
Push-Location $proyecto
try {
  flutter pub get
  if ($LASTEXITCODE -ne 0) { throw 'flutter pub get falló' }
  if (-not $SinRevisar) {
    flutter analyze --no-fatal-infos
    if ($LASTEXITCODE -ne 0) { throw 'flutter analyze encontró errores' }
    flutter test
    if ($LASTEXITCODE -ne 0) { throw 'Alguna prueba falló' }
  }
  # Si quedó una compilación hecha desde otra ruta (como R:\), CMake no la acepta: se borra.
  $cache = Join-Path $proyecto 'build\windows\x64\CMakeCache.txt'
  if ((Test-Path $cache) -and -not (Select-String -Path $cache -SimpleMatch ($proyecto -replace '\\','/') -Quiet)) {
    Remove-Item -Recurse -Force (Join-Path $proyecto 'build\windows')
  }
  flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw 'La compilación falló' }

  $salida = Join-Path $proyecto 'build\windows\x64\runner\Release'
  if (-not (Test-Path (Join-Path $salida 'RMMusic.exe'))) { throw "No encontré RMMusic.exe en $salida" }

  New-Item -ItemType Directory -Force -Path $Destino | Out-Null
  Copy-Item -Path (Join-Path $salida '*') -Destination $Destino -Recurse -Force

  # acceso directo en el menú Inicio
  $menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'RM Music.lnk'
  $ws = New-Object -ComObject WScript.Shell
  $acceso = $ws.CreateShortcut($menu)
  $acceso.TargetPath = Join-Path $Destino 'RMMusic.exe'
  $acceso.WorkingDirectory = $Destino
  $acceso.Description = 'RM Music'
  $acceso.Save()

  Write-Host ''
  Write-Host "Listo: RM Music quedó en $Destino y en el menú Inicio." -ForegroundColor Green
  Write-Host 'Ábrela y presiona F1 para ver los atajos de teclado.'
}
finally {
  Pop-Location
}
