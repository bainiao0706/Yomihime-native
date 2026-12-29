param(
  [string]$OutputDir = (Join-Path $PSScriptRoot '../frontend_flutter/build/windows/x64/runner/Release/plugins-jvm'),
  [string]$Jdk = $env:JAVA_HOME
)
$ErrorActionPreference = 'Stop'
$libs = Join-Path $PSScriptRoot '../backend/reader-runtime/build/install/reader-runtime/lib'
if ([string]::IsNullOrWhiteSpace($Jdk) -or !(Test-Path -LiteralPath (Join-Path $Jdk 'bin/jlink.exe'))) { throw "JDK with jlink.exe not found at '$Jdk'. Set JAVA_HOME or pass -Jdk." }
if (!(Test-Path "$libs/reader-runtime-*.jar")) { throw 'Run :reader-runtime:installDist first' }
if (Test-Path $OutputDir) { throw 'Select a fresh output directory to avoid mixing runtime versions.' }
# jlink can omit IMPLEMENTOR from the image. Check the JDK supplying jlink first.
function Assert-TemurinRelease([string]$Path, [switch]$Image) {
  $metadata = @(Get-Content -LiteralPath $Path)
  $vendor = @($metadata -cmatch '^IMPLEMENTOR=')
  $validVendor = ($vendor.Count -eq 1 -and $vendor[0] -ceq 'IMPLEMENTOR="Eclipse Adoptium"')
  $validVersion = ($metadata -cmatch '^JAVA_VERSION="21(?:[.+"-])').Count -eq 1
  if ($validVersion -and ($validVendor -or ($Image -and $vendor.Count -eq 0))) {
    Write-Host "Verified $Path $vendor"
    return
  }
  $msg = "Expected Eclipse Temurin 21 at $Path (found: $vendor). Other JDKs are for local preview only."
  if ($env:CI -eq 'true') { throw $msg }
  Write-Warning $msg
}
Assert-TemurinRelease -Path (Join-Path $Jdk 'release')
New-Item -ItemType Directory -Path $OutputDir | Out-Null
Copy-Item -LiteralPath $libs -Destination $OutputDir -Recurse
& "$Jdk/bin/jlink.exe" --add-modules java.se,jdk.crypto.ec,jdk.unsupported,jdk.charsets,jdk.localedata,jdk.zipfs,jdk.httpserver,jdk.naming.dns,jdk.net,jdk.jsobject,jdk.management --strip-debug --no-header-files --no-man-pages --output "$OutputDir/jre"
if ($LASTEXITCODE) {throw 'jlink failed'}
Assert-TemurinRelease -Path (Join-Path $OutputDir 'jre/release') -Image
$probeDir = Join-Path ([IO.Path]::GetTempPath()) ('yomihime-probe-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $probeDir | Out-Null
$pingFile = Join-Path $probeDir 'ping.json'
try {
  [System.IO.File]::WriteAllText($pingFile, "{`"op`":`"ping`"}`n", (New-Object System.Text.UTF8Encoding($false)))
  $answer = cmd /c "`"$OutputDir/jre/bin/java.exe`" -Dstdout.encoding=UTF-8 `"-Dsuwayomi.tachidesk.config.server.rootDir=$probeDir`" -cp `"$OutputDir/lib/*`" yomihime.WorkerKt < `"$pingFile`""
  if ($LASTEXITCODE -or $answer.Trim() -ne '{"data":"ready"}') {throw "Extension worker failed: $answer"}
} finally {
  Remove-Item -LiteralPath $probeDir -Recurse -Force -ErrorAction SilentlyContinue
}
