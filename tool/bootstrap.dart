import 'dart:io';

Future<void> main() async {
  final result = await Process.start(
    'flutter',
    ['create', '--platforms=android,linux,windows', '--project-name=brother_scanner',
      '--org=local.brotherscanner', '--no-pub', '.'],
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows,
  );
  final status = await result.exitCode;
  if (status != 0) exit(status);

  final manifest = File('android/app/src/main/AndroidManifest.xml');
  var xml = await manifest.readAsString();
  if (!xml.contains('android.permission.INTERNET')) {
    xml = xml.replaceFirst('<application',
      '<uses-permission android:name="android.permission.INTERNET"/>\n    <application');
  }
  if (!xml.contains('android:usesCleartextTraffic')) {
    xml = xml.replaceFirst('<application',
      '<application\n        android:usesCleartextTraffic="true"');
  }
  await manifest.writeAsString(xml);
  final build = File('android/app/build.gradle.kts');
  if (await build.exists()) {
    final source = await build.readAsString();
    // SDK 36 permits direct LAN access via INTERNET on Android 17.
    await build.writeAsString(source.replaceFirst(
        'targetSdk = flutter.targetSdkVersion', 'targetSdk = 36'));
  }
  final sample = File('test/widget_test.dart');
  if (await sample.exists()) {
    final source = await sample.readAsString();
    if (source.contains('Counter increments smoke test')) await sample.delete();
  }
}
