import json, os, random, sys
root = sys.argv[1]; random.seed(1); out = []
def people(name, folder, n, per):
    ids = []
    for d, _, fs in os.walk(folder):
        fs = [f for f in fs if f.lower().endswith(('.jpg', '.jpeg', '.png')) and not f.startswith('.')]
        if len(fs) >= 8: ids.append((d, sorted(fs)))
    ids.sort(); random.shuffle(ids); print(name, len(ids), file=sys.stderr)
    for d, fs in ids[:n]:
        random.shuffle(fs)
        for f in fs[:per]: out.append((name, os.path.basename(d), os.path.join(d, f)))
people('cat', root + '/cats', 70, 20)
people('dog', root + '/dogs', 90, 15)
p = root + '/annotations/instances_val2017.json'
if os.path.exists(p):
    a = json.load(open(p)); has = {}
    for x in a['annotations']:
        if 16 <= x['category_id'] <= 25: has.setdefault(x['image_id'], []).append((x['category_id'], x['bbox']))
    ims = a['images']; random.shuffle(ims)
    pets = [i for i in ims if any(c in (17, 18) for c, _ in has.get(i['id'], []))]
    others = [i for i in ims if not any(c in (17, 18) for c, _ in has.get(i['id'], []))][:1200]
    json.dump({i['file_name']: dict(w=i['width'], h=i['height'], a=has.get(i['id'], [])) for i in pets + others}, open('truth.json', 'w'))
    out += [('coco', str(i['id']), f"{root}/val2017/{i['file_name']}") for i in pets + others]
open('list.tsv', 'w').write('\n'.join('\t'.join(o) for o in out))
print(len(out), file=sys.stderr)
