param(
    [Parameter(Mandatory = $true)]
    [string]$RunnerDir,
    [string]$Version = "1.22.0",
    [string]$CacheDir = ""
)

$ErrorActionPreference = "Stop"

if ($Version -notmatch '^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$') {
    Write-Error "[prepare-onnx-directml] Invalid package version '$Version'."
    exit 1
}

# MSBuild can inherit a PowerShell 7 module path when invoking Windows
# PowerShell. Resolve the signature cmdlet from the running host's own modules.
Import-Module -Name "$PSHOME\Modules\Microsoft.PowerShell.Security\Microsoft.PowerShell.Security.psd1" -ErrorAction Stop

if ([string]::IsNullOrWhiteSpace($CacheDir)) {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $CacheDir = Join-Path $repoRoot "frontend_flutter\build\windows\onnxruntime-directml-$Version"
}

$nativeDir = Join-Path $CacheDir "runtimes\win-x64\native"
$cachedDll = Join-Path $nativeDir "onnxruntime.dll"

function Test-MicrosoftSignedDll {
    param(
        [Parameter(Mandatory = $true)]
        [string]$DllPath
    )

    if (-not (Test-Path -LiteralPath $DllPath)) {
        throw "Expected DLL not found at '$DllPath'."
    }

    $sig = Get-AuthenticodeSignature -LiteralPath $DllPath
    if ($null -eq $sig -or $sig.Status -ne [System.Management.Automation.SignatureStatus]::Valid) {
        $status = if ($null -ne $sig) { $sig.Status } else { "Missing" }
        throw "Authenticode signature verification failed for '$DllPath' (Status=$status)."
    }
    if ($null -eq $sig.SignerCertificate -or
        $sig.SignerCertificate.Subject -notmatch '(^|,\s*)O=(")?Microsoft Corporation(")?(,|$)') {
        $subject = if ($null -ne $sig.SignerCertificate) { $sig.SignerCertificate.Subject } else { "Unknown" }
        throw "Untrusted Authenticode signer for '$DllPath' (Subject=$subject)."
    }
}

function Test-OnnxDirectMlDll {
    param(
        [Parameter(Mandatory = $true)]
        [string]$DllPath
    )

    Test-MicrosoftSignedDll -DllPath $DllPath

    $bytes = [System.IO.File]::ReadAllBytes($DllPath)
    $ascii = [System.Text.Encoding]::ASCII.GetString($bytes)
    if (-not $ascii.Contains("OrtSessionOptionsAppendExecutionProvider_DML")) {
        throw "onnxruntime.dll at '$DllPath' does not export OrtSessionOptionsAppendExecutionProvider_DML."
    }

    return $bytes.Length
}

function Test-NativeDllDirectory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$DirPath
    )

    $ortDll = Join-Path $DirPath "onnxruntime.dll"
    [void](Test-OnnxDirectMlDll -DllPath $ortDll)
    foreach ($dll in (Get-ChildItem -LiteralPath $DirPath -Filter "*.dll" -File)) {
        Test-MicrosoftSignedDll -DllPath $dll.FullName
    }
}

if (Test-Path -LiteralPath $cachedDll) {
    try {
        Test-NativeDllDirectory -DirPath $nativeDir
    }
    catch {
        Write-Error "[prepare-onnx-directml] Cached DirectML DLL failed verification: $($_.Exception.Message)"
        exit 1
    }
}
else {
    $url = "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime.directml/$Version/microsoft.ml.onnxruntime.directml.$Version.nupkg"
    $cacheParent = Split-Path -Parent $CacheDir
    if (-not [string]::IsNullOrWhiteSpace($cacheParent) -and -not (Test-Path -LiteralPath $cacheParent)) {
        [void][System.IO.Directory]::CreateDirectory($cacheParent)
    }

    $stagingDir = "$CacheDir.tmp-$([guid]::NewGuid().ToString('N'))"
    $zipPath = Join-Path $stagingDir "package.zip"
    try {
        [void][System.IO.Directory]::CreateDirectory($stagingDir)
        Write-Host "[prepare-onnx-directml] Downloading $url ..."
        $protocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        if ([Enum]::IsDefined([Net.SecurityProtocolType], 'Tls13')) {
            $protocol = $protocol -bor [Net.SecurityProtocolType]::Tls13
        }
        [Net.ServicePointManager]::SecurityProtocol = $protocol
        Invoke-WebRequest -Uri $url -OutFile $zipPath -TimeoutSec 120 -UseBasicParsing
        Write-Host "[prepare-onnx-directml] Extracting to staging directory $stagingDir ..."
        Expand-Archive -LiteralPath $zipPath -DestinationPath $stagingDir -Force

        $stagedNativeDir = Join-Path $stagingDir "runtimes\win-x64\native"
        Test-NativeDllDirectory -DirPath $stagedNativeDir

        if (Test-Path -LiteralPath $zipPath) {
            Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $CacheDir) {
            Remove-Item -LiteralPath $CacheDir -Recurse -Force
        }
        Move-Item -LiteralPath $stagingDir -Destination $CacheDir
    }
    catch {
        Write-Error "[prepare-onnx-directml] Failed to download or verify DirectML package: $($_.Exception.Message)"
        exit 1
    }
    finally {
        if (Test-Path -LiteralPath $stagingDir) {
            Remove-Item -LiteralPath $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

if (-not (Test-Path -LiteralPath $cachedDll)) {
    Write-Error "[prepare-onnx-directml] Expected DLL not found at $cachedDll."
    exit 1
}

if (-not (Test-Path -LiteralPath $RunnerDir)) {
    [void][System.IO.Directory]::CreateDirectory($RunnerDir)
}

Get-ChildItem -LiteralPath $nativeDir -Filter "*.dll" -File | ForEach-Object {
    $dest = Join-Path $RunnerDir $_.Name
    Copy-Item -LiteralPath $_.FullName -Destination $dest -Force
    Write-Host "[prepare-onnx-directml] Copied $($_.Name) -> $dest"
}

$runnerDll = Join-Path $RunnerDir "onnxruntime.dll"
try {
    $sizeBytes = Test-OnnxDirectMlDll -DllPath $runnerDll
    Write-Host "[prepare-onnx-directml] Ready: $runnerDll ($([math]::Round($sizeBytes / 1MB, 2)) MB, HasDML=True)"
}
catch {
    Write-Error "[prepare-onnx-directml] Post-copy verification failed: $($_.Exception.Message)"
    exit 1
}

exit 0
