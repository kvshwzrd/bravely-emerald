import os, glob, re
H = os.path.dirname(os.path.abspath(__file__)); W = os.environ.get("BRAVELY_WEB_HOME", os.path.expanduser("~/bravely-ios")); R = os.path.abspath(H + "/../.."); B = W + '/build'; G = B + '/gen'
os.makedirs(G, exist_ok=True)
ver = open(R + '/VERSION').read().strip()
open(G + '/deck_version.h', 'w').write('#define DECK_GAME_VERSION "%s"\n#define DECK_GAME_COMMIT "1341226"\n' % ver)
D = '-DNONMATCHING -DPORTABLE -DPLATFORM_SDL2 -DPLATFORM_VITA -DRENDERER_FAST_DRAW -DVOXEL_SUPPORTED -DMODERN=1 -DUBFIX -DPLATFORM_DECK -DVITA_LOGGING -DVOXEL_CHUNK_WORKER=0 -DGL_GLEXT_PROTOTYPES'
H = os.path.dirname(os.path.abspath(__file__))
D += ' -DVITA_PARALLEL_DRAW'
I = f'-include {H}/web.h -I{R}/src/platform/deck/compat -I{R}/src/platform/vita -I{W}/gl4es/include -I{G}'
P = '-sUSE_SDL=2 -sUSE_SDL_IMAGE=2 -msimd128 -msse2'
C = '-std=gnu99 -O2 -fno-strict-aliasing -fwrapv -fno-builtin -fno-common -w -Wno-error=implicit-function-declaration -Wno-error=incompatible-pointer-types -Wno-error=incompatible-function-pointer-types -Wno-error=int-conversion -Wno-error=implicit-int -Wno-error=return-type'
o = open(B + '/build.ninja', 'w')
w = lambda s: o.write(s + '\n')
w(f'''rule c
  command = mkdir -p $$(dirname $g) && cd {R} && emcc -E -std=gnu99 -Wno-trigraphs -iquote include -iquote gflib {D} {P} -include stddef.h {I} $x $src -o $g.i && tools/preproc/preproc $g.i charmap.txt > $g && emcc -c {C} {P} -iquote include -iquote gflib -I. -Isound $g -o $out
  description = $src
rule d
  command = mkdir -p $$(dirname $out) && cd {R} && {{ printf '.include "special_ids.inc"\\n'; tools/preproc/preproc $src charmap.txt | cpp -I include -DMODERN=1 -DPORTABLE -DUBFIX | tools/preproc/preproc -ie $src charmap.txt; }} > $out.s && as --32 -I . -I sound -I {G} -o $out $out.s
  description = $src
rule s
  command = mkdir -p $$(dirname $out) && cd {R} && sed -e 's/\\.4byte/.long/g;s/\\.2byte/.short/g' $src > $out.s && as --32 -I sound -o $out $out.s
  description = $src
rule ld
  command = ld -m elf_i386 -r -o $out @$out.rsp
  rspfile = $out.rsp
  rspfile_content = $in
rule wc
  command = emcc -c -O2 {P} $in -o $out
rule gd
  command = python3 {H}/elf2wasm.py $in {B}/game_data_wasm.s {B}/obj > {B}/game_data_wasm.txt && emcc -c {B}/game_data_wasm.s -o $out''')
n = 0
with open(G + '/special_ids.inc', 'w') as f:
    for l in open(R + '/data/specials.inc'):
        m = re.match(r'\s+def_special\s+(\w+)', l)
        if m:
            f.write('.set SPECIAL_%s, %d\n' % (m[1], n)); n += 1
cs = []
for f in sorted(glob.glob(R + '/src/**/*.c', recursive=True) + glob.glob(R + '/gflib/**/*.c', recursive=True)):
    r = os.path.relpath(f, R)
    if r.endswith('.inc.c') or re.search(r'platform/vita/(vita_platform|vita_input)\.c$', r):
        continue
    ob = f'{B}/obj/{r}.o'; cs.append(ob)
    w(f'build {ob}: c {f} | {H}/web.h\n  src = {r}\n  g = {G}/{r}')
    if re.search(r'src/(intro|title_screen|credits|cable_car|rayquaza_scene)\.c$', r):
        w(f'  x = -DCTR_GBA_STAGE -include {R}/src/platform/vita/compat/ctr_gba_stage.h')
ds = []
for f in sorted(glob.glob(R + '/data/*.s') + glob.glob(R + '/sound/songs/*.s') + glob.glob(R + '/sound/songs/midi/*.s')):
    r = os.path.relpath(f, R); ob = f'{B}/data/{r}.o'; ds.append(ob)
    w(f'build {ob}: {"s" if "/songs/" in r else "d"} {f}\n  src = {r}')
w(f'build {B}/game_data.o: ld ' + ' '.join(ds))
w('build objs: phony ' + ' '.join(cs))
wm = f'{B}/obj/web_main.o'
w(f'build {wm}: wc {H}/web_main.c')
w(f'build {B}/game_data_wasm.o: gd {B}/game_data.o | objs')
L = f'-O2 --profiling-funcs -sUSE_SDL=2 -sASYNCIFY -sASYNCIFY_STACK_SIZE=1048576 -sEMULATE_FUNCTION_POINTER_CASTS -sALLOW_MEMORY_GROWTH -sINITIAL_MEMORY=268435456 -sSTACK_SIZE=4194304 -sFULL_ES2 -sMAX_WEBGL_VERSION=1 -sFORCE_FILESYSTEM -lidbfs.js -Wl,--wrap=fopen -Wl,--allow-multiple-definition --pre-js {H}/pre.js --preload-file {W}/web/fs/app0@/app0 --preload-file {R}/tools/deck/settings.txt@/seed/settings.txt'
w(f'''rule link
  command = emcc @$out.rsp {W}/gl4es/lib/libGL.a {L} -o $out
  rspfile = $out.rsp
  rspfile_content = $in
  description = link''')
w(f'build {W}/web/game.js: link ' + ' '.join(cs) + f' {wm} {B}/game_data_wasm.o | {W}/gl4es/lib/libGL.a {H}/pre.js')
w(f'default {W}/web/game.js')
print(len(cs), 'C files,', len(ds), 'data files')
