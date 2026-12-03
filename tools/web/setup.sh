#!/bin/bash
# Installs what the web/iPhone build needs, without root, into $BRAVELY_WEB_HOME (default ~/bravely-ios):
# a micromamba environment with gcc, make, cmake, libpng and Pillow (host tools), Emscripten, and gl4es
# (desktop OpenGL on WebGL), built for Emscripten. Run once on Linux or WSL.
set -euo pipefail
W=${BRAVELY_WEB_HOME:-$HOME/bravely-ios}
H=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$W/bin"
cd "$W"
export MAMBA_ROOT_PREFIX=$W/mamba
if [ ! -x bin/micromamba ]; then
    curl -fsSL -o bin/micromamba https://github.com/mamba-org/micromamba-releases/releases/latest/download/micromamba-linux-64
    chmod +x bin/micromamba
fi
[ -d mamba/envs/host ] || bin/micromamba create -y -q -n host -c conda-forge gcc gxx make cmake ninja libpng zlib pkg-config pillow python=3.12 binutils git
[ -d emsdk ] || git clone -q --depth 1 https://github.com/emscripten-core/emsdk.git
(cd emsdk && ./emsdk install latest >/dev/null && ./emsdk activate latest >/dev/null)
[ -d gl4es ] || git clone -q --depth 1 https://github.com/ptitSeb/gl4es.git
source "$H/env.sh"
# WebGL names its depth texture extension WEBGL_depth_texture; without it the depth blur gets no depth
grep -q GL_WEBGL_depth_texture gl4es/src/glx/hardext.c || sed -i 's|        S("GL_OES_depth_texture ", depthtex, 1);|        S("GL_OES_depth_texture ", depthtex, 1);\n        S("GL_WEBGL_depth_texture", depthtex, 1);|' gl4es/src/glx/hardext.c
mkdir -p gl4es/b
cd gl4es/b
emcmake cmake .. -G Ninja -DCMAKE_BUILD_TYPE=Release -DNOX11=ON -DNOEGL=ON -DSTATICLIB=ON -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_C_FLAGS="-Wno-error -Wno-implicit-function-declaration -Wno-incompatible-function-pointer-types -Wno-int-conversion" >/dev/null
ninja >/dev/null
echo "Setup done. Next: tools/fetch_assets.sh <your ROM>, then tools/web/build.sh"
