import 'dart:math';

bool needUpdate(String localVersion, String remoteVersion) {
  final local = _parseSemVer(localVersion);
  final remote = _parseSemVer(remoteVersion);
  final maxCore = max(local.core.length, remote.core.length);
  for (var i = 0; i < maxCore; i++) {
    final l = i < local.core.length ? local.core[i] : 0;
    final r = i < remote.core.length ? remote.core[i] : 0;
    if (r > l) return true;
    if (r < l) return false;
  }
  // SemVer 2.0.0: a normal version has higher precedence than a prerelease.
  if (local.preRelease.isEmpty && remote.preRelease.isEmpty) return false;
  if (local.preRelease.isNotEmpty && remote.preRelease.isEmpty) return true;
  if (local.preRelease.isEmpty && remote.preRelease.isNotEmpty) return false;
  final minPre = min(local.preRelease.length, remote.preRelease.length);
  for (var i = 0; i < minPre; i++) {
    final cmp = _comparePreReleaseId(remote.preRelease[i], local.preRelease[i]);
    if (cmp != 0) return cmp > 0;
  }
  return remote.preRelease.length > local.preRelease.length;
}

({List<int> core, List<String> preRelease}) _parseSemVer(String version) {
  var value = version.trim();
  if (value.startsWith('v') || value.startsWith('V')) {
    value = value.substring(1);
  }
  final withoutBuild = value.split('+').first;
  final dashIndex = withoutBuild.indexOf('-');
  final coreStr =
      dashIndex >= 0 ? withoutBuild.substring(0, dashIndex) : withoutBuild;
  final preStr = dashIndex >= 0 ? withoutBuild.substring(dashIndex + 1) : '';
  final core = coreStr.split('.').map(_parseVersionSegment).toList();
  final preRelease = preStr.isEmpty
      ? const <String>[]
      : preStr.split('.').where((s) => s.isNotEmpty).toList();
  return (core: core, preRelease: preRelease);
}

int _comparePreReleaseId(String a, String b) {
  if (a == b) return 0;
  final aNum = int.tryParse(a);
  final bNum = int.tryParse(b);
  if (aNum != null && bNum != null) return aNum.compareTo(bNum);
  if (aNum != null) return -1; // Numeric identifiers have lower precedence.
  if (bNum != null) return 1;
  return a.compareTo(b);
}

int _parseVersionSegment(String segment) {
  final match = RegExp(r'^\d+').firstMatch(segment);
  if (match == null) {
    return 0;
  }
  return int.parse(match.group(0)!);
}
