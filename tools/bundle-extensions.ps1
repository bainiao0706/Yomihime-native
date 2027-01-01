param(
  [string]$OutputDir = (Join-Path $PSScriptRoot '../frontend_flutter/build/windows/x64/runner/Release/plugins-jvm'),
  [string]$Jdk = $env:JAVA_HOME
)
$ErrorActionPreference = 'Stop'
$libs = Join-Path $PSScriptRoot '../backend/reader-runtime/build/install/reader-runtime/lib'
if ([string]::IsNullOrWhiteSpace($Jdk) -or !(Test-Path -LiteralPath (Join-Path $Jdk 'bin/jlink.exe'))) { throw "JDK with jlink.exe not found at '$Jdk'. Set JAVA_HOME or pass -Jdk." }
if (!(Test-Path -LiteralPath $libs) -or !(Get-ChildItem -LiteralPath $libs -Filter 'reader-runtime-*.jar' -File)) { throw 'Run :reader-runtime:installDist first' }
if (Test-Path -LiteralPath $OutputDir) { throw 'Select a fresh output directory to avoid mixing runtime versions.' }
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
try {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = Join-Path $OutputDir 'jre\bin\java.exe'
  $psi.Arguments = "`"-Dstdout.encoding=UTF-8`" `"-Dsuwayomi.tachidesk.config.server.rootDir=$probeDir`" -cp `"$OutputDir\lib\*`" yomihime.WorkerKt"
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.CreateNoWindow = $true
  $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
  $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

  $proc = New-Object System.Diagnostics.Process
  $proc.StartInfo = $psi
  $started = $false
  try {
    if (-not $proc.Start()) {
      throw 'Failed to start extension worker probe process.'
    }
    $started = $true
    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $proc.StandardInput.WriteLine('{"op":"ping"}')
    $proc.StandardInput.Close()

    $probeTimeoutMs = 30000
    if (-not $proc.WaitForExit($probeTimeoutMs)) {
      try { $proc.Kill() } catch {}
      try { [void]$proc.WaitForExit(5000) } catch {}
      throw "Extension worker probe timed out after $($probeTimeoutMs / 1000)s."
    }
    $proc.WaitForExit()
    $answer = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    if ($proc.ExitCode -ne 0 -or ([string]$answer).Trim() -ne '{"data":"ready"}') {
      throw "Extension worker failed (exit $($proc.ExitCode)): $answer $stderr"
    }
  } finally {
    if ($started) {
      try {
        if (-not $proc.HasExited) {
          $proc.Kill()
          [void]$proc.WaitForExit(5000)
        }
      } catch {}
    }
    $proc.Dispose()
  }
} finally {
  if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($probeDir)) -eq [IO.Path]::GetTempPath().TrimEnd('\')) {
    Remove-Item -LiteralPath $probeDir -Recurse -Force -ErrorAction SilentlyContinue
  }
}
