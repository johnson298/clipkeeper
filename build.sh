#!/usr/bin/env bash
#
# Build Keeper.app — gói SwiftPM executable thành ứng dụng macOS chạy được.
#
#   ./build.sh           # build + đóng gói vào ./Keeper.app
#   ./build.sh --open    # build + đóng gói + mở app
#   ./build.sh --install # build + đóng gói + chép vào /Applications
#   ./build.sh --release # build + đóng gói + tạo dist/<App>-<version>.dmg (bộ cài) và .zip để đăng GitHub Releases
#
set -euo pipefail

cd "$(dirname "$0")"

# Tên hiển thị (tên .app) khác tên executable SwiftPM; bundle ID giữ nguyên nên quyền và dữ liệu cũ không đổi.
APP_NAME="Keeper"
EXEC_NAME="ClipKeeper"
APP="${APP_NAME}.app"
BUILD_CONFIG="release"
BIN_PATH=".build/${BUILD_CONFIG}/${EXEC_NAME}"

OPEN=false
INSTALL=false
RELEASE=false
for arg in "$@"; do
  case "$arg" in
    --open) OPEN=true ;;
    --install) INSTALL=true ;;
    --release) RELEASE=true ;;
  esac
done

# Bản phát hành ký bằng Developer ID rồi gửi Apple notarize, để máy khác mở không bị Gatekeeper chặn.
ENTITLEMENTS="Resources/Keeper.entitlements"
NOTARY_PROFILE="${KEEPER_NOTARY_PROFILE:-keeper-notary}"
DEVELOPER_ID=""
if [[ "${RELEASE}" == true ]]; then
  DEVELOPER_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Developer ID Application/ {print $2; exit}')"
  if [[ -z "${DEVELOPER_ID}" ]]; then
    echo "Cảnh báo: không có chứng chỉ Developer ID — bản phát hành sẽ bị macOS chặn ở lần mở đầu." >&2
  elif ! xcrun notarytool history --keychain-profile "${NOTARY_PROFILE}" >/dev/null 2>&1; then
    echo "Lỗi: chưa đăng nhập được notarytool bằng profile '${NOTARY_PROFILE}'. Tạo bằng:" >&2
    echo "  xcrun notarytool store-credentials ${NOTARY_PROFILE} --apple-id <Apple ID> --team-id <Team ID>" >&2
    exit 1
  fi
fi

# Gửi file cho Apple kiểm tra và chờ kết quả. Nếu bị từ chối, bước staple sau đó sẽ báo lỗi và dừng.
notarize() {
  echo "==> Notarize $(basename "$1")…"
  # caffeinate: máy ngủ trong lúc chờ sẽ khoá Keychain, làm hỏng bước ký tiếp theo.
  caffeinate -i xcrun notarytool submit "$1" --keychain-profile "${NOTARY_PROFILE}" --wait
}

if [[ "${RELEASE}" == true ]]; then
  # Bản phát hành: binary universal để chạy cả Apple Silicon lẫn Intel (cần Xcode đầy đủ).
  echo "==> Biên dịch (${BUILD_CONFIG}, universal arm64 + x86_64)…"
  swift build -c "${BUILD_CONFIG}" --arch arm64 --arch x86_64
  BIN_PATH=".build/apple/Products/Release/${EXEC_NAME}"
else
  echo "==> Biên dịch (${BUILD_CONFIG})…"
  swift build -c "${BUILD_CONFIG}"
fi

if [[ ! -f "${BIN_PATH}" ]]; then
  echo "Lỗi: không tìm thấy binary tại ${BIN_PATH}" >&2
  exit 1
fi

echo "==> Tạo icon…"
ICON_DIR=".build/icon"
mkdir -p "${ICON_DIR}"
ICNS=""
if swift Tools/make_icon.swift "${ICON_DIR}/icon_1024.png" 2>/dev/null; then
  ICONSET="${ICON_DIR}/AppIcon.iconset"
  rm -rf "${ICONSET}"
  mkdir -p "${ICONSET}"
  gen() { sips -z "$1" "$1" "${ICON_DIR}/icon_1024.png" --out "${ICONSET}/$2" >/dev/null 2>&1 || true; }
  gen 16   icon_16x16.png
  gen 32   icon_16x16@2x.png
  gen 32   icon_32x32.png
  gen 64   icon_32x32@2x.png
  gen 128  icon_128x128.png
  gen 256  icon_128x128@2x.png
  gen 256  icon_256x256.png
  gen 512  icon_256x256@2x.png
  gen 512  icon_512x512.png
  cp "${ICON_DIR}/icon_1024.png" "${ICONSET}/icon_512x512@2x.png"
  if iconutil -c icns "${ICONSET}" -o "${ICON_DIR}/AppIcon.icns" >/dev/null 2>&1; then
    ICNS="${ICON_DIR}/AppIcon.icns"
  fi
else
  echo "   (bỏ qua icon — không tạo được, app vẫn chạy bình thường)"
fi

echo "==> Đóng gói ${APP}…"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS"
mkdir -p "${APP}/Contents/Resources"

cp "${BIN_PATH}" "${APP}/Contents/MacOS/${EXEC_NAME}"
cp "Resources/Info.plist" "${APP}/Contents/Info.plist"
if [[ -n "${ICNS}" ]]; then
  cp "${ICNS}" "${APP}/Contents/Resources/AppIcon.icns"
fi
echo -n "APPL????" > "${APP}/Contents/PkgInfo"

# Ký bằng chứng chỉ "Apple Development" nếu có: giữ nguyên quyền Accessibility qua các lần build.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ {print $2; exit}')"
if [[ -n "${DEVELOPER_ID}" ]]; then
  echo "==> Ký bằng Developer ID (${DEVELOPER_ID:0:8}…)…"
  # Hardened runtime là điều kiện để notarize; entitlements giữ quyền mic và camera khi bật nó.
  codesign --force --options runtime --timestamp --entitlements "${ENTITLEMENTS}" --sign "${DEVELOPER_ID}" "${APP}"
  codesign --verify --deep --strict "${APP}"
elif [[ -n "${IDENTITY}" ]]; then
  echo "==> Ký bằng Apple Development (${IDENTITY:0:8}…)…"
  codesign --force --deep --sign "${IDENTITY}" "${APP}" >/dev/null 2>&1 || {
    echo "   (ký bằng chứng chỉ thất bại — chuyển sang ad-hoc)"
    codesign --force --deep --sign - "${APP}" >/dev/null 2>&1 || true
  }
else
  echo "==> Ký ad-hoc (không tìm thấy chứng chỉ Apple Development)…"
  echo "   Lưu ý: mỗi lần build lại có thể phải cấp lại quyền Accessibility."
  codesign --force --deep --sign - "${APP}" >/dev/null 2>&1 || \
    echo "   (cảnh báo: ký ad-hoc thất bại — app vẫn chạy được trên máy bạn)"
fi

# Làm mới cache icon của Launch Services.
touch "${APP}"

echo "==> Xong: $(pwd)/${APP}"

if [[ "${RELEASE}" == true ]]; then
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${APP}/Contents/Info.plist")"
  ZIP="dist/${APP_NAME}-${VERSION}.zip"
  DMG="dist/${APP_NAME}-${VERSION}.dmg"
  mkdir -p dist
  rm -f "${ZIP}" "${DMG}" "${ZIP}.sha256" "${DMG}.sha256"

  STAGE="$(mktemp -d)"
  trap 'rm -rf "${STAGE}"' EXIT

  if [[ -n "${DEVELOPER_ID}" ]]; then
    ditto -c -k --keepParent "${APP}" "${STAGE}/notarize.zip"
    notarize "${STAGE}/notarize.zip"
    # Gắn vé notarize vào app để máy không có mạng vẫn mở được.
    xcrun stapler staple "${APP}"
    rm -f "${STAGE}/notarize.zip"
  fi

  echo "==> Đóng gói ${ZIP}…"
  # ditto giữ nguyên chữ ký, quyền và metadata của .app (zip thường làm hỏng chữ ký).
  ditto -c -k --keepParent "${APP}" "${ZIP}"

  echo "==> Tạo bộ cài ${DMG}…"
  # DMG kiểu kéo-thả: Keeper.app + lối tắt tới /Applications.
  ditto "${APP}" "${STAGE}/${APP}"
  ln -s /Applications "${STAGE}/Applications"
  hdiutil create -quiet -volname "${APP_NAME} ${VERSION}" -srcfolder "${STAGE}" \
    -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "${DMG}"

  if [[ -n "${DEVELOPER_ID}" ]]; then
    codesign --force --timestamp --sign "${DEVELOPER_ID}" "${DMG}"
    notarize "${DMG}"
    xcrun stapler staple "${DMG}"
    # Hỏi chính Gatekeeper: cả app lẫn DMG phải được chấp nhận thì mới coi là phát hành được.
    spctl --assess --type execute --verbose "${APP}"
    spctl --assess --type open --context context:primary-signature --verbose "${DMG}"
  fi

  (cd dist && shasum -a 256 "$(basename "${ZIP}")" > "$(basename "${ZIP}").sha256" \
           && shasum -a 256 "$(basename "${DMG}")" > "$(basename "${DMG}").sha256" \
           && cat ./*"-${VERSION}".*.sha256)
  echo "   Đăng lên GitHub Releases: gh release create v${VERSION} ${DMG} ${ZIP} dist/*-${VERSION}.*.sha256"
fi

if [[ "${INSTALL}" == true ]]; then
  echo "==> Chép vào /Applications…"
  BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "${APP}/Contents/Info.plist")"
  osascript -e "quit app id \"${BUNDLE_ID}\"" >/dev/null 2>&1 || true
  rm -rf "/Applications/${APP}"
  # Bản cũ tên ClipKeeper.app cùng bundle ID: bỏ đi để không có hai app trùng.
  rm -rf "/Applications/ClipKeeper.app"
  cp -R "${APP}" "/Applications/${APP}"
  echo "   Đã cài: /Applications/${APP}"
fi

if [[ "${OPEN}" == true ]]; then
  echo "==> Mở app…"
  pkill -x "${EXEC_NAME}" >/dev/null 2>&1 && sleep 1 || true
  if [[ "${INSTALL}" == true ]]; then
    open "/Applications/${APP}"
  else
    open "${APP}"
  fi
fi
