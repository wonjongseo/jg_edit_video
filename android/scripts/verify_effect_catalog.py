#!/usr/bin/env python3
"""Check exact catalog ID/order/category, 7 locales, and compile new GPU fragment shaders."""
import argparse
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
root=Path(__file__).resolve().parents[2]
app=root/"android/app/src/main"
src=app/"java/com/jongseowon/frameeditor"
apple=(root/"ios/VideoEditApp/Models/VideoEffectModels.swift").read_text()
android=(src/"model/AndroidEffectCatalog.kt").read_text()
shader=(src/"media/CatalogVideoEffect.kt").read_text()
ios_ids=re.findall(r'Entry\(id: "([^"]+)".*?animated: (true|false), category: \.(\w+)',apple)
android_ids=[(i,a,c) for i,c,a in re.findall(r'Entry\("([^"]+)", "(\w+)", (true|false)\)',android)]
assert ios_ids==android_ids and len(ios_ids)==121
bodies=dict(re.findall(r'^\s*"([a-z0-9_]+)" to "([^"]+)"',shader,re.M))
analog=set(re.search(r'val analogIds = listOf\((.*?)\)',(src/"model/AndroidVideoEffects.kt").read_text()).group(1).replace('"','').replace(' ','').split(','))
assert len(bodies)==112 and set(bodies).isdisjoint(analog)
assert set(bodies)|analog=={i for i,_,_ in ios_ids}
for locale in ('','-en','-ja','-de','-es','-fr','-zh-rCN'):
    elements=ET.parse(app/f"res/values{locale}/effect_catalog.xml").getroot()
    names={e.attrib["name"] for e in elements}
    assert len(names)==132 and {f"effect_title_{i}" for i,_,_ in ios_ids}<=names
parser=argparse.ArgumentParser()
parser.add_argument("--compile",action="store_true")
if parser.parse_args().compile:
    template=shader.split('fun fragment(kind: String): String = """',1)[1].split('""".trimIndent()',1)[0]
    with tempfile.TemporaryDirectory() as td:
        for kind,body in bodies.items():
            file=Path(td)/(kind+".frag")
            file.write_text("#version 100\n"+template.replace('${bodies.getValue(kind)}',body))
            subprocess.run(["glslangValidator","-S","frag",str(file)],check=True)
print("Android catalog: 121 exact IDs, 112 new shaders, 7 locales.")
