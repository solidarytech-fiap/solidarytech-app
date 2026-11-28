#!/usr/bin/env python3
"""Copia regras de SLO/alertas e dashboards do repo solidarytech-deploy para o
ambiente local, garantindo uma fonte unica (o que roda no cluster e o que
roda no compose sao os mesmos arquivos).

  PrometheusRule (k8s/observability/rules/*.yaml)  -> local/generated/rules/*.yaml
  ConfigMap de dashboard (k8s/observability/dashboards/*.yaml) -> local/generated/dashboards/*.json

Uso: DEPLOY_REPO=../solidarytech-deploy ./scripts/local/sync-observability.py
"""
import glob
import json
import os
import shutil
import sys

try:
    import yaml
except ImportError:
    sys.exit("PyYAML nao instalado: pip install pyyaml (ou sudo apt install python3-yaml)")

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEPLOY = os.path.abspath(os.environ.get("DEPLOY_REPO", os.path.join(ROOT, "..", "solidarytech-deploy")))
SRC = os.path.join(DEPLOY, "k8s", "observability")
OUT = os.path.join(ROOT, "local", "generated")

if not os.path.isdir(SRC):
    sys.exit(f"Nao encontrei {SRC}. Clone o solidarytech-deploy ao lado deste repo ou defina DEPLOY_REPO.")

shutil.rmtree(OUT, ignore_errors=True)
os.makedirs(os.path.join(OUT, "rules"))
os.makedirs(os.path.join(OUT, "dashboards"))

for f in sorted(glob.glob(os.path.join(SRC, "rules", "*.yaml"))):
    for doc in yaml.safe_load_all(open(f)):
        if doc and doc.get("kind") == "PrometheusRule":
            dst = os.path.join(OUT, "rules", os.path.basename(f))
            with open(dst, "w") as out:
                yaml.safe_dump({"groups": doc["spec"]["groups"]}, out, sort_keys=False, allow_unicode=True)
            n = sum(len(g["rules"]) for g in doc["spec"]["groups"])
            print(f"regras     {os.path.basename(f):28s} {n} regras")

for f in sorted(glob.glob(os.path.join(SRC, "dashboards", "*.yaml"))):
    doc = yaml.safe_load(open(f))
    for key, content in (doc or {}).get("data", {}).items():
        if key.endswith(".json"):
            dash = json.loads(content)
            with open(os.path.join(OUT, "dashboards", key), "w") as out:
                json.dump(dash, out, indent=2, ensure_ascii=False)
            print(f"dashboard  {key:28s} {dash.get('title')}")

print(f"\nGerado em {os.path.relpath(OUT, ROOT)}/ (a partir de {DEPLOY})")
