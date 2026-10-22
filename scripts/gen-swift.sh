#!/bin/sh
# gen-swift.sh
# Author: Kennt Kim
# Created: 2026-10-23 · Last updated: 2026-10-23
#
# Purpose: regenerates every committed Swift message file: the engine's (TerminalKit, buf's remote
# plugin) and the app layer's (sdTermKit, a local plugin that maps the engine's types to
# TerminalKit).
#
# Usage: scripts/gen-swift.sh

set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
scripts/protoc-gen-swift.sh >/dev/null
(cd client/TerminalKit && buf generate)
buf generate --template client/sdTermKit/buf.gen.yaml
