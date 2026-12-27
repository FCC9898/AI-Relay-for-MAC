from pathlib import Path
import os,json,shutil,tempfile
base=Path.home()/'.gemini/config'
folder=base/'sidecars/ai-relay-desktop'
src=Path(__file__).resolve().parent
folder.mkdir(parents=True,mode=0o700,exist_ok=True)
cfg=base/'config.json'
raw=cfg.read_bytes()
obj=json.loads(raw)
entry=obj.setdefault('sidecars',{}).setdefault('ai-relay-desktop',{})
for name in ('relay-agent','sidecar.json'):
    tmp=folder/(name+'.new')
    shutil.copy2(src/name,tmp)
    os.replace(tmp,folder/name)
if not entry.get('enabled'):
    entry['enabled']=True
    with tempfile.NamedTemporaryFile(dir=base,delete=False) as f:
        f.write(json.dumps(obj,ensure_ascii=False,indent=2).encode())
    if cfg.read_bytes()!=raw:raise RuntimeError('config changed, retry')
    os.replace(f.name,cfg)
print('AI Relay sidecar installed')
