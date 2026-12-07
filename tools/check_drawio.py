# -*- coding: utf-8 -*-
import io, re
import xml.etree.ElementTree as ET

for f in ['doc/arch_top.drawio', 'doc/arch_microarch.drawio']:
    t = io.open(f, encoding='utf-8').read()
    ET.fromstring(t)  # 良构性
    ids = re.findall(r'id="([^"]+)"', t)
    geo = re.findall(r'<mxGeometry x="(-?\d+)" y="(-?\d+)" width="(\d+)" height="(\d+)"', t)
    pts = re.findall(r'<mxPoint x="(-?\d+)" y="(-?\d+)"', t)
    bad = [g for g in geo for v in g if int(v) % 10 != 0]
    badp = [p for p in pts for v in p if int(v) % 10 != 0]
    dup = sorted(set(i for i in ids if ids.count(i) > 1))
    edges = t.count('edge="1"')
    dashed = t.count('dashed=1;')
    orth = t.count('edgeStyle=orthogonalEdgeStyle')
    print(f, '| cells=', len(ids), '| edges=', edges, '| dashed=', dashed,
          '| orth_edges=', orth, '| dup_ids=', dup,
          '| geo_not_x10=', len(bad), '| pt_not_x10=', len(badp))
print("ALL CHECKS DONE")
