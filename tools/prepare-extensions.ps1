param(
  [Parameter(Mandatory)][string]$RunnerDir
)
$ErrorActionPreference = 'Stop'
$runner = (Resolve-Path -LiteralPath $RunnerDir).Path
$target = Join-Path $runner 'plugins-jvm'
$backend = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../backend')).Path

# Gradle tracks Kotlin, Java, resources and dependencies, including changes
# outside reader-runtime. Never borrow files from another configuration.
Push-Location -LiteralPath $backend
try {
  & .\gradlew.bat --no-daemon -Pembedded :reader-runtime:installDist -x ktlintFormat
  if ($LASTEXITCODE) { throw 'Failed to build reader-runtime' }
} finally {
  Pop-Location
}

# Prepare and ping a complete image before publishing it. Stage outside the
# directory that gets zipped so a failed build never ships two JVMs.
$parent = Split-Path -Parent $runner
$work = Join-Path $parent ('runtime-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $work | Out-Null
$next = Join-Path $work 'next'
$previous = Join-Path $work 'previous'
try {
  & (Join-Path $PSScriptRoot 'bundle-extensions.ps1') -OutputDir $next
  if (Test-Path -LiteralPath $target) {
    $existing = Get-Item -LiteralPath $target -Force
    if (!$existing.PSIsContainer -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        (Get-ChildItem -LiteralPath $target -Force | Where-Object { $_.Name -notin @('lib','jre') })) {
      throw "Unexpected contents at $target. Move this directory aside before rebuilding."
    }
    Move-Item -LiteralPath $target -Destination $previous
  }
  try {
    Move-Item -LiteralPath $next -Destination $target
  } catch {
    if (Test-Path -LiteralPath $previous) {
      Move-Item -LiteralPath $previous -Destination $target
    }
    throw
  }
} finally {
  # Preserve the previous image if a rollback itself failed.
  if ((Split-Path -Parent (Resolve-Path -LiteralPath $work).Path) -eq $parent -and
      (!(Test-Path -LiteralPath $previous) -or !(Test-Path -LiteralPath $next))) {
    Remove-Item -LiteralPath $work -Recurse -Force
  }
}
