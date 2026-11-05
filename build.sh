#!/usr/bin/env bash
#
# Build Keeper.app — gói SwiftPM executable thành ứng dụng macOS chạy được.
#
#   ./build.sh           # build + đóng gói vào ./Keeper.app
#   ./build.sh --open    # build + đóng gói + mở app
#   ./build.sh --install # build + đóng gói + chép vào /Applications
#   ./build.sh --release # build + đóng gói + nén dist/<App>-<version>.zip để đăng GitHub Releases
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

echo "==> Biên dịch (${BUILD_CONFIG})…"
swift build -c "${BUILD_CONFIG}"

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
if [[ -n "${IDENTITY}" ]]; then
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
  echo "==> Đóng gói bản phát hành ${ZIP}…"
  mkdir -p dist
  rm -f "${ZIP}"
  # ditto giữ nguyên chữ ký, quyền và metadata của .app (zip thường làm hỏng chữ ký).
  ditto -c -k --keepParent "${APP}" "${ZIP}"
  shasum -a 256 "${ZIP}" | tee "${ZIP}.sha256"
  echo "   Tải ${ZIP} lên GitHub Releases (tag v${VERSION})."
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
