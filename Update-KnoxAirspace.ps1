# Plytz's Knox Airspace - Standalone GitHub Installer & Updater (Windows)
# Downloads the latest verified package from GitHub and installs OperationRebirth + OperationRebirth3D
# into %USERPROFILE%\Zomboid\mods\. Never runs while Project Zomboid is open.
param(
    [string]$ModsDir = (Join-Path $env:USERPROFILE 'Zomboid\mods'),
    [string]$Ref = 'main'
)
$ErrorActionPreference = 'Stop'
$repo = 'coolsk8rboy/VindictivePowerTrippingModeratorDestroyer'

if (Get-Process -Name '*ProjectZomboid*' -ErrorAction SilentlyContinue) {
    throw 'Project Zomboid is currently running. Please close the game before updating.'
}

$headers = @{ 'User-Agent' = 'KnoxAirspace-Updater' }
$manifestUrl = "https://raw.githubusercontent.com/$repo/$Ref/version.json"
Write-Host "Checking latest version from $repo ($Ref)..."
$manifest = Invoke-RestMethod -Uri $manifestUrl -Headers $headers
Write-Host "Found $($manifest.name) $($manifest.version) ($($manifest.tag), updated $($manifest.updated_utc))"

$zipUrl = if ($Ref -eq 'main' -and $manifest.latest_url) { $manifest.latest_url } else { "https://github.com/$repo/raw/$Ref/dist/PlytzsKnoxAirspace.zip" }

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("knox-update-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try {
    $zipPath = Join-Path $tmp 'PlytzsKnoxAirspace.zip'
    Write-Host "Downloading $zipUrl..."
    Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -Headers $headers

    if ($manifest.zip_sha256) {
        $expected = $manifest.zip_sha256.ToLowerInvariant()
        $actual = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $expected) { throw "SHA-256 verification failed! Expected $expected, got $actual" }
        Write-Host "SHA-256 verified: $actual"
    }

    $extractDir = Join-Path $tmp 'extract'
    Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force
    New-Item -ItemType Directory -Path $ModsDir -Force | Out-Null

    foreach ($mod in 'OperationRebirth', 'OperationRebirth3D') {
        $src = Join-Path $extractDir $mod
        $dst = Join-Path $ModsDir $mod
        if (-not (Test-Path -LiteralPath $src)) { throw "Archive missing $mod folder" }
        if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Recurse -Force }
        Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
    }
    Write-Host "Installed $($manifest.name) $($manifest.version) into $ModsDir"
} finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
}