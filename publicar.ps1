# Publica RM-Music.apk en la laptop para que TODOS los teléfonos (también el
# tuyo) vean "Hay una versión nueva → Actualizar" al abrir RM Music.
#
# Uso (en PowerShell, desde esta carpeta):
#   .\publicar.ps1
#   .\publicar.ps1 -Notas "Cola editable"
#
# Usa tu acceso SSH "lab" (en casa). Fuera de casa:
#   .\publicar.ps1 -Servidor usuario@IP-DE-TAILSCALE
param(
    [string]$Notas = "",
    [string]$Servidor = "lab"
)
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

$apk = Join-Path $PSScriptRoot "RM-Music.apk"
if (-not (Test-Path $apk)) { throw "No encuentro RM-Music.apk" }

# versión y build salen de pubspec.yaml (version: 1.2.0+4)
$line = Select-String -Path pubspec.yaml -Pattern '^version:\s*([\d.]+)\+(\d+)' | Select-Object -First 1
if (-not $line) { throw "No encuentro la versión en pubspec.yaml" }
$version = $line.Matches[0].Groups[1].Value
# El APK es solo arm64 (--split-per-abi): Android le suma 2000 al build, y eso compara la app.
$code = 2000 + [int]$line.Matches[0].Groups[2].Value

$json = @{ code = $code; name = $version; notes = $Notas; by = "PC"; at = (Get-Date -Format "yyyy-MM-dd HH:mm") } | ConvertTo-Json -Compress
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))

$dest = "/srv/docker/navidrome/rm-data/app"
Write-Host "Subiendo RM Music $version (build $code) a $Servidor ..." -ForegroundColor Green
Write-Host "(te pide la contraseña de tu llave SSH una sola vez)"
# Una sola conexión: el APK va por la entrada estándar, se guarda con nombre
# temporal y al final se activa, para que nadie baje un archivo a medias.
$remote = "cat > $dest/subiendo.apk && echo $b64 | base64 -d > $dest/version.json.tmp && " +
          "mv $dest/subiendo.apk $dest/RM-Music.apk && mv $dest/version.json.tmp $dest/version.json && " +
          "ls -l $dest/RM-Music.apk && cat $dest/version.json"
cmd /c "ssh $Servidor ""$remote"" < ""$apk"""
if ($LASTEXITCODE -ne 0) {
    Write-Host "`nSi dice 'Permission denied', la carpeta necesita prepararse una vez:" -ForegroundColor Yellow
    Write-Host "  ssh -t $Servidor `"sudo mkdir -p $dest && sudo chown -R $USER $dest`""
    throw "Falló la subida (código $LASTEXITCODE)"
}
Write-Host "`nListo: los teléfonos verán la actualización al abrir RM Music." -ForegroundColor Green
