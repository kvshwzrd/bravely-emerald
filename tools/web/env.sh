W=${BRAVELY_WEB_HOME:-$HOME/bravely-ios}
export EM_CONFIG=$W/emsdk/.emscripten EMSDK=$W/emsdk
export PATH=$W/emsdk/upstream/emscripten:$(ls -d $W/emsdk/node/*/bin | head -1):$W/mamba/envs/host/bin:$PATH
