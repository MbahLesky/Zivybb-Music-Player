import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:zivybb/features/settings/application/app_info_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppInfo', () {
    test('default constructor exposes expected defaults', () {
      const info = AppInfo();
      expect(info.appName, 'Zivybb');
      expect(info.packageName, 'com.iamlespa.zivybb');
      expect(info.version, '1.15.1');
      expect(info.buildNumber, '32');
      expect(info.versionWithBuild, 'v1.15.1+32');
      expect(info.displayVersion, 'Version 1.15.1 (Build 32)');
    });

    test('custom values are formatted correctly', () {
      const info = AppInfo(
        appName: 'TestApp',
        packageName: 'com.example.test',
        version: '2.0.1',
        buildNumber: '42',
      );
      expect(info.appName, 'TestApp');
      expect(info.versionWithBuild, 'v2.0.1+42');
      expect(info.displayVersion, 'Version 2.0.1 (Build 42)');
    });

    test('appInfoProvider resolves with mock platform values', () async {
      PackageInfo.setMockInitialValues(
        appName: 'Zivybb Test',
        packageName: 'com.iamlespa.zivybb.test',
        version: '1.15.1',
        buildNumber: '32',
        buildSignature: '',
      );

      final container = ProviderContainer();
      addTearDown(container.dispose);

      final appInfo = await container.read(appInfoProvider.future);
      expect(appInfo.appName, 'Zivybb Test');
      expect(appInfo.packageName, 'com.iamlespa.zivybb.test');
      expect(appInfo.version, '1.15.1');
      expect(appInfo.buildNumber, '32');
      expect(appInfo.displayVersion, 'Version 1.15.1 (Build 32)');
    });
  });
}
