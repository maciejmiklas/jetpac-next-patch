#!/bin/bash
# Builds the patch for the Next: build/JetpacPatch.nex (needs sjasmplus).
# First builds the template from its source (src/game/) and checks that it is data/template.nex.
cd "$(dirname "$0")" || exit 1
mkdir -p build || exit 1

(cd src/game && sjasmplus template.asm --zxnext=cspect --outprefix=../../build/) || exit 1
cmp -s build/template.nex data/template.nex ||
  { echo "build/template.nex differs from data/template.nex" >&2; exit 1; }

cd src && sjasmplus main.asm --zxnext=cspect --outprefix=../build/ --sym=../build/JetpacPatch.sym
