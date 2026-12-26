param(
  [string]$OutputDir = (Join-Path $PSScriptRoot '../frontend_flutter/build/windows/x64/runner/Release/plugins-jvm'),
  [string]$Jdk = $env:JAVA_HOME
)
$ErrorActionPreference = 'Stop'
$libs = Join-Path $PSScriptRoot '../backend/reader-runtime/build/install/reader-runtime/lib'
if ([string]::IsNullOrWhiteSpace($Jdk) -or !(Test-Path -LiteralPath (Join-Path $Jdk 'bin/jlink.exe'))) { throw "JDK with jlink.exe not found at '$Jdk'. Set JAVA_HOME or pass -Jdk." }
if (!(Test-Path "$libs/reader-runtime-*.jar")) { throw 'Run :reader-runtime:installDist first' }
if (Test-Path $OutputDir) { throw 'Select a fresh output directory to avoid mixing runtime versions.' }
New-Item -ItemType Directory -Path $OutputDir | Out-Null
Copy-Item -LiteralPath $libs -Destination $OutputDir -Recurse
& "$Jdk/bin/jlink.exe" --add-modules java.se,jdk.crypto.ec,jdk.unsupported,jdk.charsets,jdk.localedata,jdk.zipfs,jdk.httpserver,jdk.naming.dns,jdk.net,jdk.jsobject,jdk.management --strip-debug --no-header-files --no-man-pages --output "$OutputDir/jre"
if ($LASTEXITCODE) {throw 'jlink failed'}
$releaseFile = Join-Path $OutputDir 'jre/release'
if (-not (Test-Path -LiteralPath $releaseFile)) {
  $msg = "Missing jre/release in bundled JRE at '$OutputDir/jre'."
  if ($env:CI -eq 'true') { throw $msg }
  Write-Warning $msg
} else {
  $implementorLine = Get-Content -LiteralPath $releaseFile | Where-Object { $_ -like 'IMPLEMENTOR=*' } | Select-Object -First 1
  if (-not ($implementorLine -match 'Eclipse Adoptium')) {
    $detected = if ($implementorLine) { $implementorLine } else { 'IMPLEMENTOR=unknown' }
    $msg = "Bundled JRE uses a non-Temurin JDK ($detected, e.g. Oracle JDK). This bundle is for local preview only and must NOT be publicly redistributed."
    if ($env:CI -eq 'true') { throw $msg }
    Write-Warning $msg
  }
}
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
