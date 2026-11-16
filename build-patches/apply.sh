#!/bin/sh
# AGP9/Flutter3.50 构建补丁:把 build-patches/ 里的 gradle 文件覆盖回 .pub-cache
# 用途:pub get / 换机 / 镜像更换后,插件目录被重置时重打
set -e
B=${PUB_CACHE:-$HOME/.pub-cache}/hosted/pub.flutter-io.cn
D=$(cd "$(dirname "$0")" && pwd)
for p in app_settings-5.2.0 mobile_scanner-5.2.3 package_info_plus-8.3.1 \
         flutter_image_compress_common-1.1.1 flutter_secure_storage-9.2.4 speech_to_text-7.5.0; do
  cp "$D/$p/build.gradle" "$B/$p/android/build.gradle"
  echo "patched $p"
done
cp "$D/remote_pi_identity-build.gradle.kts" \
   "$(cd "$(dirname "$0")/.." && pwd)/app/packages/remote_pi_identity/android/build.gradle.kts"
echo "patched remote_pi_identity"
