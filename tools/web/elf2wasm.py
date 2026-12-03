# game_data.o (i386 ELF, -r) -> wasm assembly; function signatures are read from the compiled wasm objects
import struct, sys, glob
elf, out, objdir = sys.argv[1:4]

def leb(b, p):
    r = s = 0
    while True:
        c = b[p]; p += 1; r |= (c & 127) << s; s += 7
        if c < 128:
            return r, p

T = {0x7f: 'i32', 0x7e: 'i64', 0x7d: 'f32', 0x7c: 'f64'}

def funcs(path, res):
    b = open(path, 'rb').read()
    if b[:4] != b'\0asm':
        return
    p = 8; types = []; fn = []
    while p < len(b):
        sid = b[p]; n, q = leb(b, p + 1); e = q + n
        if sid == 1:
            c, q = leb(b, q)
            for _ in range(c):
                q += 1; k, q = leb(b, q); a = [T.get(x, 'i32') for x in b[q:q+k]]; q += k
                k, q = leb(b, q); r = [T.get(x, 'i32') for x in b[q:q+k]]; q += k
                types.append((a, r))
        elif sid == 2:
            c, q = leb(b, q)
            for _ in range(c):
                for _ in (0, 1):
                    k, q = leb(b, q); q += k
                kd = b[q]; q += 1
                if kd == 0:
                    t, q = leb(b, q); fn.append(t)
                elif kd == 3:
                    q += 2
                elif kd == 4:
                    q += 1; _, q = leb(b, q)
                else:
                    if kd == 1:
                        q += 1
                    f = b[q]; q += 1; _, q = leb(b, q)
                    if f & 1:
                        _, q = leb(b, q)
        elif sid == 3:
            c, q = leb(b, q)
            for _ in range(c):
                t, q = leb(b, q); fn.append(t)
        elif sid == 0:
            k, q = leb(b, q); nm = b[q:q+k]; q += k
            if nm == b'linking':
                _, q = leb(b, q)
                while q < e:
                    st = b[q]; sz, q = leb(b, q + 1); z = q + sz
                    if st == 8:
                        c, q = leb(b, q)
                        for _ in range(c):
                            kd = b[q]; fl, q = leb(b, q + 1)
                            if kd in (0, 2, 4, 5):
                                i, q = leb(b, q)
                                if not (fl & 0x10) or fl & 0x40:
                                    k, q = leb(b, q); s = b[q:q+k].decode(); q += k
                                    if kd == 0 and not fl & 0x10 and not fl & 2:
                                        res[s] = types[fn[i]]
                            elif kd == 1:
                                k, q = leb(b, q); q += k
                                if not fl & 0x10:
                                    for _ in range(3):
                                        _, q = leb(b, q)
                            else:
                                _, q = leb(b, q)
                    q = z
        p = e

sig = {}
for f in glob.glob(objdir + '/**/*.o', recursive=True):
    funcs(f, sig)
d = open(elf, 'rb').read()
shoff, = struct.unpack_from('<I', d, 32)
shn, shs = struct.unpack_from('<HH', d, 48)
S = [struct.unpack_from('<10I', d, shoff + 40 * i) for i in range(shn)]
cs = lambda o: d[o:d.index(b'\0', o)].decode()
sy = next(i for i in range(shn) if S[i][1] == 2)
st = S[S[sy][6]][4]
Y = []
for i in range(S[sy][5] // 16):
    n, v, z, inf, o, x = struct.unpack_from('<IIIBBH', d, S[sy][4] + 16 * i)
    Y.append((cs(st + n), v, z, inf >> 4, inf & 15, x))
keep = [i for i in range(shn) if S[i][2] & 2 and S[i][5] and S[i][1] in (1, 8)]
blob = open(out + '.bin', 'wb'); L = []; ext = set(); base = 0; bad = {}
for i in keep:
    data = bytearray(d[S[i][4]:S[i][4] + S[i][5]]) if S[i][1] == 1 else bytearray(S[i][5])
    rel = {}
    for r in range(shn):
        if S[r][1] == 9 and S[r][7] == i:
            for k in range(S[r][5] // 8):
                o, inf = struct.unpack_from('<II', d, S[r][4] + 8 * k)
                if inf & 255 != 1:
                    bad[inf & 255] = bad.get(inf & 255, 0) + 1
                    continue
                rel[o] = Y[inf >> 8]
    lab = {}
    for s in Y:
        if s[5] == i and s[3] >= 1 and s[0]:
            lab.setdefault(s[1], []).append(s[0])
    blob.write(data)
    L.append('.section .data.gd%d,"",@\n.p2align 4\n.type gd_%d,@object\ngd_%d:\n.size gd_%d,%d' % (i, i, i, i, len(data)))
    cuts = sorted(set(lab) | set(rel) | {o + 4 for o in rel} | {0, len(data)})
    ends = sorted(lab) + [len(data)]
    nx = dict(zip(ends, ends[1:]))
    for a, b in zip(cuts, cuts[1:] + [None]):
        for s in lab.get(a, []):
            L.append('.globl %s\n.type %s,@object\n%s:\n.size %s,%d' % (s, s, s, s, max(nx.get(a, a) - a, 1)))
        if b is None:
            break
        if a in rel:
            s = rel[a]; ad, = struct.unpack_from('<i', data, a)
            if s[5] and s[5] < 0xff00:
                t = 'gd_%d' % s[5]; ad += s[1]
            else:
                t = s[0]; ext.add(t)
            L.append('.int32 %s%s' % (t, '%+d' % ad if ad else ''))
        else:
            L.append('.incbin "%s",%d,%d' % (out + '.bin', base + a, b - a))
    base += len(data)
h = ['.functype %s (%s) -> (%s)' % (s, ', '.join(sig[s][0]), ', '.join(sig[s][1])) for s in sorted(ext) if s in sig]
open(out, 'w').write('\n'.join(['.text'] + h + L) + '\n')
print('data %d KB, %d external refs, %d functions, odd relocs %s' % (base >> 10, len(ext), len(h), bad))
