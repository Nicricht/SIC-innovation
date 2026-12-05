# Validate the actual MV3 extension package in a clean Chromium profile.
# No real course, credentials or provider requests.
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from playwright.sync_api import sync_playwright, expect

root = Path(__file__).resolve().parent.parent
extension = root / 'extension'
source = (root / 'lab' / 'sic-one-click.html').read_text(encoding='utf-8')
assert (extension / 'lab' / 'lab.js').read_text(encoding='utf-8').strip() == source.split('<script>')[1].split('</script>')[0].strip()
assert (extension / 'lab' / 'lab.css').read_text(encoding='utf-8').strip() == source.split('<style>')[1].split('</style>')[0].strip()

with TemporaryDirectory() as profile, sync_playwright() as p:
    context = p.chromium.launch_persistent_context(
        profile, channel='chromium', headless=True,
        args=[f'--disable-extensions-except={extension}', f'--load-extension={extension}'])
    worker = context.service_workers[0] if context.service_workers else context.wait_for_event('serviceworker')
    extension_id = worker.url.split('/')[2]
    page = context.new_page()
    external = []
    page.on('request', lambda r: external.append(r.url) if r.url.startswith(('http:', 'https:')) else None)
    page.goto(f'chrome-extension://{extension_id}/lab/index.html')
    output = page.locator('#output')
    expect(output).to_be_visible()
    expect(output).to_contain_text('"aprobado": true')
    result = json.loads(output.inner_text())
    assert result['aprobado'] and result['consultasGroq'] == 0
    assert result['pantallasCapturadas'] == 3 and result['pantallasSeleccionadas'] == 3
    assert result['enviosSimulados'] == 1 and result['ejecuciones'] == 1
    page.click('#run')
    expect(output).to_contain_text('"reutilizado": true')
    reused = json.loads(output.inner_text())
    assert reused['ejecuciones'] == 1 and reused['enviosSimulados'] == 1
    assert not external
    context.close()
print('MV3 packaged offline lab: automatic execution, local receipt, reuse, no network OK')
