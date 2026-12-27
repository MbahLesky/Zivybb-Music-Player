import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Metadata about the application binary (version, build number, package name).
class AppInfo {
  final String appName;
  final String packageName;
  final String version;
  final String buildNumber;

  const AppInfo({
    this.appName = 'Zivybb',
    this.packageName = 'com.iamlespa.zivybb',
    this.version = '1.15.1',
    this.buildNumber = '32',
  });

  /// Displays version and build in tag format, e.g. "v1.15.1+32".
  String get versionWithBuild => 'v$version+$buildNumber';

  /// Displays human-readable version and build, e.g. "Version 1.15.1 (Build 32)".
  String get displayVersion => 'Version $version (Build $buildNumber)';
}

/// Provides runtime application metadata from [PackageInfo], with a fallback
/// to compile-time defaults for tests and headless environments.
final appInfoProvider = FutureProvider<AppInfo>((ref) async {
  try {
    final info = await PackageInfo.fromPlatform();
    return AppInfo(
      appName: info.appName.isNotEmpty ? info.appName : 'Zivybb',
      packageName: info.packageName.isNotEmpty
          ? info.packageName
          : 'com.iamlespa.zivybb',
      version: info.version.isNotEmpty ? info.version : '1.15.1',
      buildNumber: info.buildNumber.isNotEmpty ? info.buildNumber : '32',
    );
  } catch (_) {
    return const AppInfo();
  }
});
