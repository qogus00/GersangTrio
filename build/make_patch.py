"""patch.json 생성 : 설치 폴더 기준 상대경로 → SHA-256
사용법: python make_patch.py <소스폴더(app·사용설명.txt 가 있는 곳)> <버전>"""
import hashlib, json, os, sys
root, ver = sys.argv[1], sys.argv[2]
files = {}
for base in ['app', '사용설명.txt']:
    p = os.path.join(root, base)
    paths = [p] if os.path.isfile(p) else [os.path.join(d, f) for d, _, fs in os.walk(p) for f in fs]
    for fp in sorted(paths):
        rel = os.path.relpath(fp, root).replace(os.sep, '/')
        files[rel] = hashlib.sha256(open(fp, 'rb').read()).hexdigest()
prev = {}
try: prev = json.load(open(os.path.join(root, "patch.json"), encoding="utf-8"))
except Exception: pass
out = {"version": ver, "minVersion": prev.get("minVersion", "1.6.1"), "files": files,
       "delete": prev.get("delete", ["거상트리오 실행.bat", ".gitignore", "app/changelog.txt"])}
json.dump(out, open(os.path.join(root, 'patch.json'), 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
print(len(files), 'files')
