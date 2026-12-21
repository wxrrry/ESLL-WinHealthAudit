import os, subprocess, tempfile, time, socket, sys
from pathlib import Path
from playwright.sync_api import sync_playwright
with tempfile.TemporaryDirectory() as tmp, sync_playwright() as pw:
    with socket.socket() as sock:
        sock.bind(('127.0.0.1',0))
        port=str(sock.getsockname()[1])
    url='http://127.0.0.1:'+port
    proc=subprocess.Popen(['powershell.exe','-NoProfile','-ExecutionPolicy','Bypass','-File','gui/app.ps1','-NoBrowser','-NoTray','-Port',port],env=dict(os.environ,LOCALAPPDATA=tmp))
    try:
        browser=pw.chromium.launch(channel='msedge',headless=True)
        page=browser.new_page(viewport=dict(width=1536,height=960))
        errors=[]
        page.on('pageerror',lambda e: errors.append(str(e)))
        page.on('response',lambda r: print(r.status,r.url[:88]) if r.status>=400 else None)
        page.on('request',lambda r: errors.append('external') if not r.url.startswith((url,'data:','blob:')) else None)
        time.sleep(2)
        for lang in ['en','ru']:
            page.request.post(url+'/api/settings?lang='+lang)
            page.goto(url+'/?nointro=1&nosplash=1&lang='+lang)
            page.wait_for_timeout(2000)
            assert page.locator("html").get_attribute("lang") == lang
            for mod in 'overview monitor drivers programs storage optimizer privacy automation benchmark tester audit'.split():
                page.locator('[data-mod="'+mod+'"]').first.click(timeout=4000)
                page.wait_for_timeout(900)
                r=page.request.get(url+'/api/state',timeout=90000)
                page.wait_for_timeout(450)
                view=page.locator('main.content' if mod=='audit' else '#mod-view')
                print(lang,mod,view.inner_text()[:30].replace('\n',' '),len(view.inner_text()),errors[:2],flush=True)
                assert r.ok and page.locator('.mod-btn.active').get_attribute('data-mod') == mod
                assert view.is_visible() and view.inner_text().strip()
                if mod == 'tester':
                    page.locator('.kbd-wrap').focus()
                    for key in ['w','a','s','d','Space']:
                        page.keyboard.press(key)
                    assert page.locator('.kbd-key.hit').count() == 5
                if mod == 'benchmark':
                    for key in ['cpu','mem','gpu']:
                        page.locator('#bnc-'+key).click()
                        page.wait_for_function("key => !['...', '—'].includes(document.querySelector('#bnc-'+key+'-v').textContent)",arg=key)
                    assert page.locator('#bnc-cpu-v').inner_text().isdigit()
                    assert page.locator('#bnc-mem-v').inner_text().isdigit()
                    print('WebGL',page.locator('#bnc-gpu-d').inner_text(),flush=True)
                if mod in ['tester','benchmark'] and len(sys.argv)>1:
                    page.screenshot(style="#machine-wrap{visibility:hidden!important}",path=str(Path(sys.argv[1])/(mod+'-'+lang+'.png')))
                if mod == 'tester':
                    page.locator('#kbd-rst').click()
                    assert not page.locator('#kbd-last').inner_text()
                    assert page.locator('.kbd-key.hit').count() == 0
        browser.close()
        assert not errors,errors[:5]
    finally:
        proc.terminate()
        proc.wait()
