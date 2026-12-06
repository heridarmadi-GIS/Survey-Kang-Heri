#!/usr/bin/env bash
# Menyesuaikan versi Gradle/Kotlin/NDK hasil `flutter create` agar cocok dengan plugin terbaru.
set -euo pipefail
cd android
for f in settings.gradle settings.gradle.kts; do
  [ -f "$f" ] || continue
  sed -i -E 's/(org\.jetbrains\.kotlin\.android"?\)?\s+version\s+")[^"]+"/\12.1.0"/' "$f"
  sed -i -E 's/(com\.android\.application"?\)?\s+version\s+")[^"]+"/\18.7.3"/' "$f"
  echo "== $f"; grep -nE "kotlin|com.android.application" "$f"
done
sed -i -E 's#distributionUrl=.*#distributionUrl=https\\://services.gradle.org/distributions/gradle-8.10.2-all.zip#' gradle/wrapper/gradle-wrapper.properties
for f in app/build.gradle app/build.gradle.kts; do
  [ -f "$f" ] || continue
  sed -i -E 's/ndkVersion\s*=?\s*flutter\.ndkVersion/ndkVersion = "27.0.12077973"/' "$f"
  echo "== $f"; grep -nE "ndkVersion|minSdk|applicationId" "$f"
done
