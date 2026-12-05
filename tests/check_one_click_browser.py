# Prueba local del botón del laboratorio (requiere Playwright y Chromium instalados).
# Sin red, sin cuentas y sin automatizar ninguna plataforma externa.
from pathlib import Path
from playwright.sync_api import sync_playwright

source = Path(__file__).resolve().parent.parent / 'lab' / 'sic-one-click.html'
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page()
    external = []
    page.on('request', lambda r: external.append(r.url) if r.url.startswith(('http:', 'https:')) else None)
    page.set_content(source.read_text(encoding='utf-8'), wait_until='load')
    results = page.evaluate('Promise.all([sicLabRun(),sicLabRun(),sicLabRun()])')
    assert all(r['aprobado'] and r['ejecuciones'] == 1 and r['enviosSimulados'] == 1 for r in results)
    assert all(r['pantallasCapturadas'] == 3 and r['pantallasSeleccionadas'] == 3 and r['respuestas'] == [2, 1, None] for r in results)
    assert all(r['resultadoSimulado'] == {'fixture': 'synthetic-zeta-v1', 'score': 3, 'total': 3} for r in results)
    page.click('#run')
    page.wait_for_function('JSON.parse(document.getElementById("output").textContent).reutilizado === true')
    result = page.evaluate('JSON.parse(document.getElementById("output").textContent)')
    assert result['ejecuciones'] == 1 and result['enviosSimulados'] == 1
    assert not external
    browser.close()
print('Una ejecución y un envío simulado ante tres solicitudes concurrentes; reutilización correcta; sin red.')
