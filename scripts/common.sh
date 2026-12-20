# Shared setup for the build and release scripts. Source it; don't run it.
die() { echo "error: $*" >&2; exit 1; }

# Find a macOS SDK. Use the selected Xcode, or any Xcode in /Applications if that fails.
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null)}"
if ! SDK=$(xcrun --sdk macosx --show-sdk-path 2>/dev/null); then
  for x in /Applications/Xcode*.app/Contents/Developer; do
    [ -d "$x" ] || continue
    export DEVELOPER_DIR="$x"
    SDK=$(xcrun --sdk macosx --show-sdk-path 2>/dev/null) && break
  done
fi
[ -n "${SDK:-}" ] || die "No macOS SDK found. Install Xcode or the Command Line Tools."

# The page that ships has no web fonts: accounts limited to approved websites block them.
strip_page() { grep -v -e "fonts.googleapis.com" -e "fonts.gstatic.com" "$1"; }

# Builds tools/mll-sign into build/ when needed and prints its path.
sign_tool() {
  mkdir -p build
  if [ ! -x build/mll-sign ] || [ tools/mll-sign.swift -nt build/mll-sign ]; then
    swiftc -O -swift-version 5 -sdk "$SDK" tools/mll-sign.swift -o build/mll-sign >&2 || die "couldn't build mll-sign"
  fi
  echo "$PWD/build/mll-sign"
}
