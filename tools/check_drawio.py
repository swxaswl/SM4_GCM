# -*- coding: utf-8 -*-
"""doc/arch_*.drawio 全量自检：良构性 / 坐标 10 倍 / ID 唯一 / 全正交 / 语义化 ID。"""
import glob
import io
import re
import xml.etree.ElementTree as ET

files = sorted(glob.glob('doc/arch_*.drawio'))
all_ok = True
for f in files:
    t = io.open(f, encoding='utf-8').read()
    ET.fromstring(t)  # 良构性
    ids = re.findall(r'\bid="([^"]+)"', t)
    geo = re.findall(r'<mxGeometry x="(-?\d+)" y="(-?\d+)" width="(\d+)" height="(\d+)"', t)
    pts = re.findall(r'<mxPoint x="(-?\d+)" y="(-?\d+)"', t)
    bad = [g for g in geo for v in g if int(v) % 10 != 0]
    badp = [p for p in pts for v in p if int(v) % 10 != 0]
    dup = sorted(set(i for i in ids if ids.count(i) > 1))
    edges = t.count('edge="1"')
    dashed = t.count('dashed=1;')
    orth = t.count('edgeStyle=orthogonalEdgeStyle')
    non_orth = edges - orth
    bad_id = [i for i in ids if not re.match(r'^(n_|c_|e_|arch_)', i) and i not in ('0', '1')]
    ok = (not dup) and (not bad) and (not badp) and non_orth == 0 and not bad_id
    all_ok = all_ok and ok
    print(f, '| cells=%d | edges=%d | dashed=%d | orth=%d | dup=%s | geo_x10=%d | pt_x10=%d | bad_id=%s | %s'
          % (len(ids), edges, dashed, orth, dup, len(bad), len(badp), bad_id, 'PASS' if ok else 'FAIL'))
print('ALL CHECKS', 'PASS' if all_ok else 'FAIL')
