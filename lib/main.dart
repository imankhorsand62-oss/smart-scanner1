name: Build Android APK

on:
  push:
    branches: [ main, master ]
  workflow_dispatch:

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout repository
        uses: actions/checkout@v4

      - name: Set up Java 17
        uses: actions/setup-java@v4
        with:
          distribution: 'temurin'
          java-version: '17'

      - name: Set up Flutter
        uses: subosito/flutter-action@v2
        with:
          channel: 'stable'
          cache: true

      - name: Generate Android project files
        run: |
          flutter create --platforms=android --org com.smartscanner --project-name smart_scanner /tmp/scaffold
          cp -r /tmp/scaffold/android ./android

      - name: Configure AndroidManifest
        run: |
          python3 - << 'EOF'
          p = 'android/app/src/main/AndroidManifest.xml'
          with open(p, 'r', encoding='utf-8') as f:
              s = f.read()
          perm = '    <uses-permission android:name="android.permission.INTERNET"/>\n'
          if 'android.permission.INTERNET' not in s:
              s = s.replace('<application', perm + '    <application', 1)
          s = s.replace('android:label="smart_scanner"', 'android:label="اسکنر هوشمند"')
          queries = """    <queries>
                  <intent>
                      <action android:name="android.intent.action.DIAL" />
                      <data android:scheme="tel" />
                  </intent>
              </queries>\n"""
          if '<queries>' not in s:
              s = s.replace('</manifest>', queries + '</manifest>', 1)
          with open(p, 'w', encoding='utf-8') as f:
              f.write(s)
          EOF

      - name: Get dependencies
        run: flutter pub get

      - name: Build Release APK
        run: flutter build apk --release

      - name: Upload APK
        uses: actions/upload-artifact@v4
        with:
          name: smart-scanner-apk
          path: build/app/outputs/flutter-apk/app-release.apk
