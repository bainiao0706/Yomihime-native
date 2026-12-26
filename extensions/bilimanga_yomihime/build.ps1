$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$jdkBin = Join-Path $env:JAVA_HOME "bin"
$javac = Join-Path $jdkBin "javac.exe"
$jarTool = Join-Path $jdkBin "jar.exe"
$runtime = Join-Path $scriptDir "../../backend/reader-runtime/build/install/reader-runtime/lib"

if (-not (Test-Path $javac)) { throw "javac not found: $javac" }
if (-not (Test-Path $jarTool)) { throw "jar.exe not found: $jarTool" }
if (-not (Test-Path $runtime)) { throw "Build :reader-runtime:installDist first" }

$classesDir = Join-Path $scriptDir ("build\classes-" + [guid]::NewGuid())
$distDir = Join-Path $scriptDir "dist"
$outJar = Join-Path $distDir "bilimanga-yomihime-v1.0.0.jar"

New-Item -ItemType Directory -Path $classesDir -Force | Out-Null
New-Item -ItemType Directory -Path $distDir -Force | Out-Null

$sources = Get-ChildItem (Join-Path $scriptDir "src") -Recurse -Filter "*.java" | ForEach-Object { $_.FullName }
if (-not $sources) { throw "No Java source files found" }

Write-Host "Compiling $($sources.Count) source file(s)..."
& $javac -encoding UTF-8 --release 17 -cp "$runtime/*" -d $classesDir $sources
if ($LASTEXITCODE -ne 0) { throw "javac failed with exit code $LASTEXITCODE" }

Copy-Item (Join-Path $scriptDir "AndroidManifest.xml") (Join-Path $classesDir "AndroidManifest.xml") -Force

& $jarTool cf $outJar -C $classesDir .
if ($LASTEXITCODE -ne 0) { throw "jar failed with exit code $LASTEXITCODE" }

Write-Host "Built: $outJar"
Get-Item $outJar | Select-Object FullName, Length, LastWriteTime
