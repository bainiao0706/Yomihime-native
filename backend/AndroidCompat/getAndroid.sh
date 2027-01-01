#!/usr/bin/env bash

# Copyright (C) Contributors to the Suwayomi project
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

# This is a bash script to create android.jar stubs

set -euo pipefail
for dep in curl base64 zip mktemp; do
  command -v "$dep" >/dev/null || { echo "Missing dependency: $dep" >&2; exit 1; }
done

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
mkdir -p "$root/AndroidCompat/lib"
work="$(mktemp -d "$root/AndroidCompat/lib/stubs.XXXXXXXX")"
trap 'rm -f -- "$work/android.jar"; rmdir -- "$work"' EXIT
cd "$work"
echo "Getting required Android.jar..."
curl --fail --show-error --silent "https://android.googlesource.com/platform/prebuilts/sdk/+/6cd31be5e4e25901aadf838120d71a79b46d9add/30/public/android.jar?format=TEXT" | base64 --decode > android.jar

# zip returns 12 if the archive has no matching entries.
remove_classes() {
    zip --delete "$@" || { local status=$?; [[ $status == 12 ]] || return "$status"; }
}

# We need to remove any stub classes that we have implementations for
echo "Patching JAR..."

echo "Removing org.json..."
remove_classes android.jar org/json/*

echo "Removing org.apache..."
remove_classes android.jar org/apache/*

echo "Removing org.w3c..."
remove_classes android.jar org/w3c/*

echo "Removing org.xml..."
remove_classes android.jar org/xml/*

echo "Removing org.xmlpull..."
remove_classes android.jar org/xmlpull/*

echo "Removing junit..."
remove_classes android.jar junit/*

echo "Removing javax..."
remove_classes android.jar javax/*

echo "Removing java..."
remove_classes android.jar java/*

echo "Removing overridden classes..."
remove_classes android.jar android/app/Application.class
remove_classes android.jar android/app/Service.class
remove_classes android.jar android/net/Uri.class
remove_classes android.jar 'android/net/Uri$Builder.class'
remove_classes android.jar android/os/Environment.class
remove_classes android.jar android/text/format/Formatter.class
remove_classes android.jar android/text/Html.class

# Dedup overridden Android classes
ABS_JAR="$work/android.jar"
function dedup() {
    pushd "$1"
    CLASSES="$(find ./* -type f)"
    echo "$CLASSES" | while read -r class
    do
        NAME="${class#./}"
        NAME="${NAME%.*}"
        echo "Processing class: $NAME"
        remove_classes "$ABS_JAR" "$NAME.class" "$NAME\$*.class" "${NAME}Kt.class" "${NAME}Kt\$*.class" > /dev/null
    done
    popd
}

cd "$root"
dedup AndroidCompat/src/main/java
dedup server/src/main/kotlin
mv -- "$ABS_JAR" "$root/AndroidCompat/lib/android.jar"
echo "Done!"
