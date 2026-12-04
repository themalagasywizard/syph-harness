#!/bin/sh
# Xcode build phase: puts the engine inside Syph.app.
#   Contents/Helpers/node            Node.js (when the engine build includes it)
#   Contents/Resources/Engine/       server.mjs, defaults, the web UI
#   Contents/Resources/inspect.js    the in-app browser's inspect script (contracts/shell/inspect.js)
# The engine is built by scripts/build-engine-mac.mjs into apple/macOS/build/Engine. When it is missing or
# older than the engine's sources, this builds it (needs Node 22+ and `npm ci` in the repo).
set -eu
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.volta/bin:$HOME/.nvm/current/bin:$PATH"
REPO="$(cd "${SRCROOT}/../.." && pwd)"
ENGINE="${SRCROOT}/build/Engine"
RES="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
HELPERS="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Helpers"

stale() {
  [ ! -f "$ENGINE/server.mjs" ] && return 0
  [ -n "$(find "$REPO/core/src" "$REPO/core/defaults" "$REPO/server/src" -newer "$ENGINE/server.mjs" -type f 2>/dev/null | head -1)" ]
}

if stale; then
  if command -v node >/dev/null 2>&1 && [ -d "$REPO/node_modules/esbuild" ]; then
    case "$(uname -m)" in arm64) ARCH=arm64 ;; *) ARCH=x64 ;; esac
    [ "${SYPH_ENGINE_NODE:-}" != "" ] && ARCH="$SYPH_ENGINE_NODE"
    echo "Building the engine (node: $ARCH)…"
    (cd "$REPO" && node scripts/build-engine-mac.mjs --node "$ARCH")
  elif [ -f "$ENGINE/server.mjs" ]; then
    echo "warning: The engine in apple/macOS/build/Engine is older than its sources. Run npm ci, then node scripts/build-engine-mac.mjs."
  else
    echo "error: No engine to bundle. In the repo, run: npm ci && node scripts/build-engine-mac.mjs"
    exit 1
  fi
fi

mkdir -p "$RES/Engine" "$HELPERS"
rsync -a --delete --exclude node "$ENGINE/" "$RES/Engine/"
cp "$REPO/contracts/shell/inspect.js" "$RES/inspect.js"
if [ -f "$ENGINE/node" ]; then
  cp -f "$ENGINE/node" "$HELPERS/node"
  chmod 755 "$HELPERS/node"
  # Sign Node with the app's identity and the JIT entitlements V8 needs under the hardened runtime.
  # Ad-hoc builds ("-") keep Node's own signature from nodejs.org when it is valid.
  IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:-}"
  if [ "${CODE_SIGNING_ALLOWED:-YES}" = "YES" ] && [ -n "$IDENTITY" ] && [ "$IDENTITY" != "-" ]; then
    codesign --force --options runtime --timestamp --entitlements "${SRCROOT}/Config/node.entitlements" --sign "$IDENTITY" "$HELPERS/node"
  elif ! codesign --verify "$HELPERS/node" >/dev/null 2>&1; then
    codesign --force --sign - "$HELPERS/node" || true
  fi
else
  rm -f "$HELPERS/node"
  echo "note: No Node.js bundled; Syph will use the node on your login PATH."
fi
