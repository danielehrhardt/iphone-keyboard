#!/bin/zsh
# Builds out/typer.apk with nothing but the Android SDK and a JDK 17: ANDROID_HOME=… ./build.sh
set -e; cd ${0:A:h}
SDK=${ANDROID_HOME:-~/Library/Android/sdk}; BUILD=$(ls -d $SDK/build-tools/* | tail -1); JAR=$(ls $SDK/platforms/*/android.jar | tail -1)
export JAVA_HOME=${JAVA_HOME:-$(/usr/libexec/java_home -v 17)}
rm -rf out; mkdir -p out/classes
$JAVA_HOME/bin/javac --release 11 -cp $JAR -d out/classes src/de/codext/typer/*.java
$BUILD/d8 --lib $JAR --min-api 29 --output out out/classes/de/codext/typer/*.class
$BUILD/aapt2 link -o out/base.apk --manifest AndroidManifest.xml -I $JAR; (cd out && zip -q base.apk classes.dex)
$BUILD/zipalign -f 4 out/base.apk out/aligned.apk
$JAVA_HOME/bin/keytool -genkeypair -keystore out/debug.keystore -storepass android -keypass android -alias d -keyalg RSA -validity 9999 -dname CN=Typer 2>/dev/null
$BUILD/apksigner sign --ks out/debug.keystore --ks-pass pass:android --out out/typer.apk out/aligned.apk
