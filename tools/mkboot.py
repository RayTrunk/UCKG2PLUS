import struct, sys, hashlib
kern, dtb, out, cmdline = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
k = open(kern,'rb').read() + open(dtb,'rb').read()
page = 4096; base = 0x80000000
hdr = struct.pack('<8s10I16s512s32s', b'ANDROID!', len(k), base+0x8000, 0, base+0x01000000,
    0, base+0xf00000, base+0x100, page, 0, 0, b'', cmdline.encode(), b'')
hdr += b'\0'*1024
pad = lambda b: b + b'\0'*((-len(b)) % page)
img = pad(hdr) + pad(k)
open(out,'wb').write(img)
print(len(img), hashlib.sha256(img).hexdigest())
