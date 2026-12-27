import os, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
for i in z.infolist():
    n = i.filename.encode('ascii', 'replace').decode().replace('?', '_')
    if i.is_dir() or '..' in n or n.startswith('/') or '__MACOSX' in n: continue
    p = os.path.join(sys.argv[2], n); os.makedirs(os.path.dirname(p), exist_ok=True)
    open(p, 'wb').write(z.read(i))
