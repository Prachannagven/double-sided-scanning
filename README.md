# Brother Scanner

A standalone Android, Linux, and Windows app for scanning both sides of a stack
with a simplex automatic document feeder. The app sends scan jobs directly to
the scanner over the local network and processes pages locally.

## Requirements

### To scan

- A Brother DCP-B7535DW or another scanner with an eSCL simplex ADF that
  advertises JPEG or PNG output.
- An Android device, Linux PC, or Windows PC on the same local network as the
  scanner, with the scanner's IP address or full eSCL base URL.

### To build from source

- **All platforms:** Flutter SDK with Dart 3.6 or later, Git, and internet
  access to download dependencies. Add Flutter's `bin` directory to your PATH.
  [Flutter installation](https://docs.flutter.dev/install/manual)
- **Android:** Android Studio with the Android SDK and command-line tools.
  Accept the SDK licenses with `flutter doctor --android-licenses`.
  [Android setup](https://docs.flutter.dev/platform-integration/android/setup)
- **Linux:** Clang, CMake, Ninja, pkg-config, GTK 3 development headers, and
  the C++ standard library development package. On Ubuntu, install
  `clang cmake ninja-build pkg-config libgtk-3-dev libstdc++-12-dev`.
  [Linux setup](https://docs.flutter.dev/platform-integration/linux/setup)
- **Windows:** A Windows build machine with Visual Studio and its
  **Desktop development with C++** workload.
  [Windows setup](https://docs.flutter.dev/platform-integration/windows/setup)

Run `flutter doctor -v` to check the toolchain for your target platform.

## Build

Install Flutter and its prerequisites for the target platform, then run from
this directory:

```sh
dart tool/bootstrap.dart
flutter pub get
flutter analyze
flutter test
```

The bootstrap generates the three Flutter runners and configures Android for
local HTTP scanning. Build with `flutter build apk` for Android,
`flutter build linux` on Linux, or `flutter build windows` on Windows.

## Scan

1. Connect the device and printer to the same network. Enter the printer IP
   or its full eSCL base URL, then choose **Connect scanner**.
2. Choose Color, Grayscale, or Black & White and a DPI supported by the feeder.
3. Load the fronts face up, top edge first, and press **Start**.
4. Choose **Export fronts** or **Scan backs**. Reload with the backs face up
   and the last sheet from the front pass first. Press **Go**.
5. Check the preview and rotate the backs if necessary. Save a multipage PDF,
   a single page as PNG or JPG, or a ZIP of numbered images.

## Hardware verification

The backend requires a working eSCL simplex feeder endpoint with JPEG or PNG
output. Verify capabilities by opening
`http://PRINTER-IP/eSCL/ScannerCapabilities` on the local network. If needed,
use `airscan-discover` on Linux to find the advertised endpoint.

Before relying on the app, scan three double-sided sheets labeled F1/B1,
F2/B2, and F3/B3. Verify that the second pass feeds B3 first, the preview reads
F1, B1, F2, B2, F3, B3, and each export preserves that order. Repeat on Android,
Linux, and Windows. Also check fronts-only export, blank backs, mismatched
page counts, cancellation, and recovery after an interrupted back pass.
