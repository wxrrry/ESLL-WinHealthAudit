"""Run from the root after build.cmd. Standard library only."""
import http.client
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time
import urllib.parse

core = 'bin/WinHealthAudit.Core.exe'
def check(condition, name):
    if not condition:
        raise AssertionError(name)
    print('PASS', name, flush=True)

def request(path, data=None, headers=None, status=200):
    conn = http.client.HTTPConnection('127.0.0.1', port, timeout=90)
    try:
        conn.request('GET' if data is None else 'POST', '/api/'+path,
                     None if data is None else json.dumps(data, ensure_ascii=False).encode(), headers or {})
        response = conn.getresponse()
        raw = response.read()
        if response.status != status:
            raise AssertionError((path, response.status, raw[:90]))
        if status == 200 and path != 'report':
            return json.loads(raw)
        return raw
    finally:
        conn.close()

with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)/'проверка'
    folder.mkdir()
    for arg in ['0','366','abc']:
        check(subprocess.run([core,'--days',arg],capture_output=True).returncode == 2,'days '+arg)
    run = subprocess.run([core,'--days','1','--json','--out',str(folder)],capture_output=True,timeout=180)
    doc = json.loads(run.stdout)
    print('seconds',doc['seconds'])
    check(run.returncode == min(99,doc['counts']['critical']), 'finding exit code')
    check(len(doc['checks']) == 11 and all(c['elapsedMs'] >= 0 and not c['aborted'] for c in doc['checks']), '11 checks')
    check(doc['health'] == max(0,100-8*doc['counts']['critical']-2*doc['counts']['warning']), 'score')
    check(Path(doc['report']).read_text(encoding='utf-8-sig').count('Duration: ') == 11,'Markdown UTF-8')
    with socket.socket() as sock:
        sock.bind(('127.0.0.1',0))
        port = sock.getsockname()[1]
    settings = Path(tmp)/'WinHealthAudit/settings.json'
    settings.parent.mkdir()
    settings.write_text(json.dumps(dict(lang='ru',days=7,hidden=['legacy'],notify=False)),encoding='utf-8-sig')
    proc = subprocess.Popen(['powershell.exe','-NoProfile','-ExecutionPolicy','Bypass','-File',
        'gui/app.ps1','-NoTray','-NoBrowser','-Port',str(port)],env=dict(os.environ,LOCALAPPDATA=tmp))
    try:
        for i in range(50):
            try:
                state = request('state')
                break
            except ConnectionRefusedError:
                time.sleep(.2)
        check(state['settings']['hidden']==['legacy'] and state['days']==7,'legacy settings')
        check(request('state',headers={'Origin':'https://example.invalid'},status=403),'foreign origin denied')
        check(request('run',status=405),'GET run denied')
        check(request('mod/system/unknown',{})['ok'] is False,'unknown action denied')
        check(request('job/start',{'mod':'system','action':'overview'})['ok'] is False,'job allowlist')
        job = request('job/start',dict(mod='storage',action='scan',args=dict(path=str(folder))))
        for i in range(100):
            result = request('job/status?id='+job['id'])
            if result['done']:
                break
            time.sleep(.25)
        check(result['result']['fileCount']==1,'Unicode storage job')
        check(request('job/status?id='+job['id'],status=404),'finished job released')
        request('settings?out='+urllib.parse.quote(str(folder)),{})
        request('run?days=1',{})
        for i in range(180):
            state = request('state')
            if state['phase'] != 'running':
                break
            time.sleep(1)
        check(state['phase']=='done' and len(state['result']['checks'])==11,'GUI engine bridge '+state['error'])
        check(b'Duration:' in request('report'),'report download')
        check(len(state['history'])==1,'history')
        check(request('mod/benchmark/cpu',{})['primes']==11301,'CPU benchmark')
    finally:
        proc.terminate()
        proc.wait()
