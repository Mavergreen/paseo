# platform: macOS-only -- target volume receipt and framework
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
_aqua_present() {
  pkgutil --volume "$ROOT/" --pkg-info Wowfunhappy.AquaWebKitFrameworks >/dev/null 2>&1 || return 1
  _base=$(cd -P "$ROOT/" && pwd -P) || return 1
  _fw="${_base%/}/System/Library/Frameworks/WebKit.framework"
  [ "$(cd -P "$_fw/Versions/A" && pwd -P)" = "$_fw/Versions/A" ] &&
    [ "$(readlink "$_fw/WebKit")" = Versions/Current/WebKit ] &&
    [ "$(readlink "$_fw/Versions/Current")" = A ] &&
    [ "$_fw/WebKit" -ef "$_fw/Versions/A/WebKit" ] &&
    [ ! -L "$_fw/Versions/A/WebKit" ] && [ -f "$_fw/Versions/A/WebKit" ] &&
    LC_ALL=C file -b "$_fw/Versions/A/WebKit" | grep -Eq 'Mach-O 64-bit (x86_64 dynamically linked shared library|dynamically linked shared library x86_64)' &&
    LC_ALL=C grep -aqF WKAquaWebKitLayerHostingView "$_fw/Versions/A/WebKit" &&
    LC_ALL=C grep -aqF '_OBJC_CLASS_$_WKWebView' "$_fw/Versions/A/WebKit"
}
if ! _aqua_present; then
  echo "Install AquaWebKit on the target volume from https://github.com/Wowfunhappy/WebKit/releases and try again." >&2
  exit 1
fi
