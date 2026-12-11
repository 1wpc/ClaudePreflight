import json
from pathlib import Path
import shutil
import subprocess
import tempfile

script_dir = Path(__file__).resolve().parent
backup = Path((script_dir / 'backup-path').read_text().strip()).expanduser()
mock = r"""#!/usr/bin/python3
import json, os, pathlib, shutil, sys
root=pathlib.Path(__file__).resolve().parents[1]
path=root/'state.json'
s=json.loads(path.read_text())
name=pathlib.Path(sys.argv[0]).name
a=sys.argv[1:]
def finish(code=0,text=''):
 path.write_text(json.dumps(s))
 if text: print(text)
 sys.exit(code)
if name=='id': finish(text='502' if 'wang' in a else '0')
if name=='chown': finish()
if name=='pgrep':
 finish(0 if ('0' in a or s['desktop']) else 1)
if name=='pkill':
 s['desktop']=False; s['tun']=False; finish()
if name=='route': finish(text='interface: '+('utun1024' if s['tun'] else 'en0'))
if name=='install':
 if '-d' in a: pathlib.Path(a[-1]).mkdir(parents=True,exist_ok=True)
 else: shutil.copyfile(a[-2],a[-1])
 finish()
if name=='launchctl':
 if a[0]=='print': finish(0 if s['job'] else 113)
 if a[0]=='bootstrap': s['job']=s['pf']=s['guard']=True
 if a[0]=='bootout': s['job']=False
 if a[0]=='asuser': s['desktop']=s['tun']=True
 finish()
if name=='pfctl':
 if '-n' in a: finish()
 if '-F' in a:
  s['guard']=a[-1]=='rules' and s['job'];finish()
 if '-sr' in a:
  if '-a' in a: finish(text='clash-guard-block-v1' if s['guard'] else '')
  finish(text='anchor "com.apple/*" all')
 if '-ss' in a: finish()
 if '-X' in a: s['pf']=False;finish()
 if 'info' in a: finish(text='Status: '+('Enabled' if s['pf'] else 'Disabled'))
 finish()
if name=='sudo':
 if 'core.py' in ' '.join(a):
  sub=a[-1]
  if sub=='simulate-dead': s['dead']=True
  if sub=='disable-tun': s['tun']=False
  if sub=='reset': s['tun']=True;s['dead']=False
  if sub=='inspect': finish(0 if s['tun'] and not s['dead'] else 1)
  finish()
 if 'curl' in ' '.join(a):
  u=a[-1]
  rc,http=0,'200'
  if not s['tun'] and s['guard']: rc,http=28,'000'
  elif s['dead'] and 'baidu.com' not in u: rc,http=7,'000'
  elif 'claude.ai' in u: http='403'
  if s['inject_failure'] and not s['tun'] and '1.1.1.1' in u: rc,http=0,'200'
  finish(rc,http if '-w' in a else 'loc=US' if rc==0 else '')
finish(99)
"""
installer = (backup/'install-and-test.sh').read_text()
with tempfile.TemporaryDirectory(prefix='pf-flow-',dir=script_dir) as folder:
    root = Path(folder)
    backup_mock=root/'backup'
    stage=backup_mock/'pf-stage'
    stage.mkdir(parents=True)
    (backup_mock/'config').mkdir()
    for name in ('pf.rules','watch.sh','off.sh','core.py','local.clash-guard.plist'):
        shutil.copyfile(backup/'pf-stage'/name,stage/name)
    (backup_mock/'config/verge.yaml').write_text('fixture: true')
    (backup_mock/'restore.sh').write_text('#!/bin/sh\nexit 0\n')
    note=root/'emergency'
    note.write_text('emergency fixture')
    dest=root/'installed'
    plist=root/'installed.plist'
    pf_fake={'/usr/bin/id','/usr/sbin/chown','/usr/bin/pgrep','/usr/bin/pkill','/sbin/route','/usr/bin/install','/bin/launchctl','/sbin/pfctl','/usr/bin/sudo'}
    cmds=root/'cmds';cmds.mkdir()
    exe=cmds/'mock';exe.write_text(mock);exe.chmod(0o700)
    for c in pf_fake:(cmds/Path(c).name).symlink_to(exe.name)
    mapping={c:str(cmds/Path(c).name) for c in pf_fake}
    mapping.update({'/Library/Application Support/clash-guard':str(dest),'/Library/LaunchDaemons/local.clash-guard.plist':str(plist),str(Path.home() / 'Desktop' / '断网急救.txt'):str(note)})
    def replace(text):
        for before,after in mapping.items():text=text.replace(before,after)
        return text
    (stage/'off.sh').write_text(replace((stage/'off.sh').read_text()))
    entry=backup_mock/'install-and-test.sh'
    entry.write_text(replace(installer))
    state=root/'state.json'
    original={'desktop':True,'tun':True,'guard':False,'job':False,'pf':False,'dead':False}
    for inject in (True,False):
        state.write_text(json.dumps(dict(original,inject_failure=inject)))
        current=subprocess.run(['/bin/sh',str(entry)],capture_output=True,text=True,timeout=30)
        out=current.stdout+current.stderr
        final=json.loads(state.read_text())
        if inject:
            assert current.returncode==1 and '10 FAIL' in out and '验收中止' in out and not final['guard'] and final['tun'],out
            print('Mocked failed rehearsal: guard rollback and TUN recovery verified')
        else:
            assert current.returncode==0 and all(f'{i} PASS' in out for i in range(7,12)),out
            assert final['guard'] and final['tun'] and final['desktop'],final
            print('Mocked successful run: all five checkpoints and terminal exit verified')
