# Copyright (C) Contributors to the Suwayomi project
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

# This is a windows only PowerShell script to create android.jar stubs

$ErrorActionPreference = 'Stop'
$lib = Join-Path $PSScriptRoot 'lib'
New-Item -ItemType Directory -Force -Path $lib | Out-Null
$android_jar = Join-Path $lib ("android-" + [guid]::NewGuid() + ".jar")
$target = Join-Path $lib 'android.jar'

function New-AndroidStub {
    Write-Output "Getting required Android.jar..."
    $androidEncoded = (Invoke-WebRequest -Uri "https://android.googlesource.com/platform/prebuilts/sdk/+/6cd31be5e4e25901aadf838120d71a79b46d9add/30/public/android.jar?format=TEXT" -UseBasicParsing).content


    [IO.File]::WriteAllBytes($android_jar, [Convert]::FromBase64String($androidEncoded))

    # We need to remove any stub classes that we have implementations for
    Write-Output "Patching JAR..."

    [Reflection.Assembly]::LoadWithPartialName('System.IO.Compression') | Out-Null

    function Remove-Files-Zip($zipfile, $paths)
    {
        $stream = [IO.FileStream]::new($zipfile, [IO.FileMode]::Open)
        $mode   = [IO.Compression.ZipArchiveMode]::Update
        $zip = $null
        try {
            $zip    = [IO.Compression.ZipArchive]::new($stream, $mode)

            $pathArray = @($paths)
            $entriesToDelete = [System.Collections.Generic.List[object]]::new()

            foreach ($entry in $zip.Entries) {
                foreach ($p in $pathArray) {
                    if ($entry.FullName -like $p) {
                        $entriesToDelete.Add($entry)
                        break
                    }
                }
            }

            foreach ($entry in $entriesToDelete) {
                Write-Output "Deleting: $($entry.FullName)"
                $entry.Delete()
            }

        } finally {
            if ($null -ne $zip) { $zip.Dispose() }
            $stream.Dispose()
        }
    }

    Write-Output "Removing org.json..."
    Remove-Files-Zip $android_jar 'org/json/*'

    Write-Output "Removing org.apache..."
    Remove-Files-Zip $android_jar 'org/apache/*'

    Write-Output "Removing org.w3c..."
    Remove-Files-Zip $android_jar 'org/w3c/*'

    Write-Output "Removing org.xml..."
    Remove-Files-Zip $android_jar 'org/xml/*'

    Write-Output "Removing org.xmlpull..."
    Remove-Files-Zip $android_jar 'org/xmlpull/*'

    Write-Output "Removing junit..."
    Remove-Files-Zip $android_jar 'junit/*'

    Write-Output "Removing javax..."
    Remove-Files-Zip $android_jar 'javax/*'

    Write-Output "Removing java..."
    Remove-Files-Zip $android_jar 'java/*'

    Write-Output "Removing overriden classes..."
    Remove-Files-Zip $android_jar @(
        'android/app/Application.class',
        'android/app/Service.class',
        'android/net/Uri.class',
        'android/net/Uri$Builder.class',
        'android/os/Environment.class',
        'android/text/format/Formatter.class',
        'android/text/Html.class'
    )

    function Dedupe($path)
    {
        $root = (Resolve-Path -LiteralPath $path).Path
        $classLookup = @{}

        Get-ChildItem -LiteralPath $root -File -Recurse | ForEach-Object {
            $rel  = $_.FullName.Substring($root.Length).TrimStart('\', '/')
            $rel  = $rel -replace '\\', '/'
            $name = $rel -replace '\.[^.]+$', ''

            "Processing class: $name"
            $classLookup[$name] = $true
        }

        $stream = [IO.FileStream]::new($android_jar, [IO.FileMode]::Open)
        $mode   = [IO.Compression.ZipArchiveMode]::Update
        $zip = $null
        try {
            $zip = [IO.Compression.ZipArchive]::new($stream, $mode)
            $entriesToDelete = [System.Collections.Generic.List[object]]::new()

            foreach ($entry in $zip.Entries) {
                if ($entry.FullName -notlike '*.class') { continue }

                # Matching patterns:
                # "$name.class"
                # "$name`$*.class"
                # "${name}Kt.class"
                # "${name}Kt`$*.class"

                $name       = $entry.FullName -replace '\.class$', ''
                $name       = $name -replace '\$.*$', ''
                $kotlinName = $name -replace 'Kt$', ''

                if ($classLookup.ContainsKey($name) -or
                    ($name -ne $kotlinName -and $classLookup.ContainsKey($kotlinName))) {
                    $entriesToDelete.Add($entry)
                }
            }

            foreach ($entry in $entriesToDelete) {
                $entry.Delete()
            }
        }
        finally {
            if ($null -ne $zip) { $zip.Dispose() }
            $stream.Dispose()
        }
    }

    Dedupe (Join-Path $PSScriptRoot 'src/main/java')
    Dedupe (Join-Path (Split-Path -Parent $PSScriptRoot) 'server/src/main/kotlin')
}

try {
    New-AndroidStub
    if (Test-Path -LiteralPath $target) {
        [IO.File]::Replace($android_jar, $target, [NullString]::Value)
    } else {
        [IO.File]::Move($android_jar, $target)
    }
} finally {
    [IO.File]::Delete($android_jar)
}

Write-Output "Done!"
