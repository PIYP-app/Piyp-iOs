import base64, gzip, json, os, struct
def q(b):
    if not b: return None
    d = base64.b64decode(b); v = struct.unpack('<%df' % (len(d) // 4), d)
    m = max(map(abs, v)) or 1
    return base64.b64encode(bytes((round(x / m * 127) & 255) for x in v)).decode()
rows = []
for l in open('rows.jsonl'):
    r = json.loads(l)
    for s in r['sightings']: s['print'] = q(s.get('print')); s['tight'] = q(s.get('tight'))
    rows.append(r)
t = json.load(open('truth.json')) if os.path.exists('truth.json') else None
gzip.open('pack.gz', 'wt').write(json.dumps(dict(rows=rows, truth=t)))
