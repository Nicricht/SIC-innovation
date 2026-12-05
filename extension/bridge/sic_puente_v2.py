"""Puente local Innovacien -> Groq. Python 3, sin dependencias externas."""
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
import subprocess
import shutil
import re

HOST, PORT = '127.0.0.1', 8765
ORIGIN = 'https://innovacien.com'
MODEL = 'openai/gpt-oss-120b'
API = 'https://api.groq.com/openai/v1/chat/completions'
MAX_BYTES = 64000
MAX_CHARS = 16000
MAX_CALLS = 100
calls = 0


# Usa el cliente PowerShell que ya funcionó en el equipo del usuario.
# No altera proxies, permisos, identidad del cliente ni controles del proveedor.
PS_SCRIPT = r"""
$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$body = [Console]::In.ReadToEnd()
try {
    $utf8 = [System.Text.Encoding]::UTF8
    $http = Invoke-WebRequest -Uri 'https://api.groq.com/openai/v1/chat/completions' -Method Post -Headers @{Authorization = ('Bearer ' + $env:GROQ_API_KEY)} -ContentType 'application/json; charset=utf-8' -Body $utf8.GetBytes($body) -UseBasicParsing -TimeoutSec 90 -ErrorAction Stop
    $r = $utf8.GetString($http.RawContentStream.ToArray()) | ConvertFrom-Json -ErrorAction Stop
    $out = @{status=[int]$http.StatusCode; respuesta=$r.choices[0].message.content; usage=$r.usage}
} catch {
    $status = 502
    if ($_.Exception.Response) { try { $status = [int]$_.Exception.Response.StatusCode } catch {} }
    $detalle = $_.ErrorDetails.Message
    if (-not $detalle) { $detalle = $_.Exception.Message }
    $out = @{status=$status; detalle=$detalle}
}
[Console]::WriteLine(($out | ConvertTo-Json -Depth 8 -Compress))
"""


def detalle_seguro(value):
    value = str(value or '')
    key = os.environ.get('GROQ_API_KEY', '')
    if key:
        value = value.replace(key, '[REDACTADO]')
    value = re.sub(r'gsk_[A-Za-z0-9_-]+', '[REDACTADO]', value)
    try:
        data = json.loads(value)
        err = data.get('error', {})
        if isinstance(err, dict):
            value = str(err.get('message') or err.get('code') or 'Error de API')
    except (ValueError, AttributeError):
        if '<html' in value.lower() or '<!doctype' in value.lower():
            return 'El servicio devolvio HTML en lugar de JSON; posible proxy o filtro de red.'
    return value[:350]


def consultar(prompt, max_completion_tokens=None):
    global calls
    if calls >= MAX_CALLS:
        return 429, {'error': 'Limite local de consultas por sesion alcanzado'}
    ps = shutil.which('powershell.exe') or shutil.which('pwsh.exe')
    if not ps:
        return 503, {'error': 'PowerShell no encontrado'}
    calls += 1
    # Mantiene el mismo formato que la prueba exitosa de PowerShell.
    payload = {'model': MODEL, 'messages': [{'role': 'user', 'content': prompt}]}
    if max_completion_tokens is not None:
        payload['max_completion_tokens'] = max_completion_tokens
    try:
        proc = subprocess.run([ps, '-NoProfile', '-NonInteractive', '-Command', PS_SCRIPT],
                              input=json.dumps(payload, ensure_ascii=True).encode('ascii'),
                              capture_output=True, timeout=110)
        if proc.returncode != 0:
            return 502, {'error': 'PowerShell no pudo completar la solicitud',
                         'detalle': detalle_seguro(proc.stderr.decode('utf-8', 'replace'))}
        data = json.loads(proc.stdout.decode('utf-8-sig'))
        status = int(data['status'])
        if status != 200:
            if not 400 <= status <= 599:
                status = 502
            return status, {'error': 'Groq HTTP ' + str(status),
                            'detalle': detalle_seguro(data.get('detalle'))}
        msg = data.get('respuesta')
        if not isinstance(msg, str) or not msg.strip():
            return 502, {'error': 'Groq no devolvio texto utilizable'}
        result = {'respuesta': msg, 'modelo': MODEL, 'consultas': calls}
        usage = data.get('usage')
        if isinstance(usage, dict):
            keys = ('prompt_tokens', 'completion_tokens', 'total_tokens')
            if all(type(usage.get(k)) is int and usage[k] >= 0 for k in keys):
                result['usage'] = {k: usage[k] for k in keys}
        return 200, result
    except (OSError, subprocess.TimeoutExpired, ValueError, KeyError, TypeError):
        return 502, {'error': 'No se pudo obtener una respuesta valida de PowerShell'}


class Puente(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass  # No registra preguntas, claves ni respuestas.

    def origen_valido(self):
        return (self.headers.get('Origin') == ORIGIN and
                self.headers.get('Host') == f'{HOST}:{PORT}')

    def responder(self, status, data=None):
        body = b'' if data is None else json.dumps(data, ensure_ascii=False).encode('utf-8')
        self.send_response(status)
        if self.origen_valido():
            self.send_header('Access-Control-Allow-Origin', ORIGIN)
            self.send_header('Access-Control-Allow-Methods', 'POST, OPTIONS')
            self.send_header('Access-Control-Allow-Headers', 'Content-Type')
            self.send_header('Access-Control-Allow-Private-Network', 'true')
            self.send_header('Vary', 'Origin')
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def do_OPTIONS(self):
        if not self.origen_valido() or self.path != '/analizar':
            return self.responder(403, {'error': 'Origen o ruta no permitidos'})
        self.responder(204)

    def do_POST(self):
        if not self.origen_valido() or self.path != '/analizar':
            return self.responder(403, {'error': 'Origen o ruta no permitidos'})
        if self.headers.get_content_type() != 'application/json':
            return self.responder(415, {'error': 'Se requiere JSON'})
        try:
            size = int(self.headers.get('Content-Length', '0'))
            if not 0 < size <= MAX_BYTES:
                return self.responder(413, {'error': 'Solicitud demasiado grande o vacia'})
            self.connection.settimeout(15)
            payload = json.loads(self.rfile.read(size).decode('utf-8'))
            prompt = payload.get('prompt')
            cap = payload.get('max_completion_tokens')
            if cap is not None and (type(cap) is not int or not 256 <= cap <= 2000):
                raise ValueError()
            if not isinstance(prompt, str) or not 0 < len(prompt.strip()) <= MAX_CHARS:
                raise ValueError()
        except (ValueError, AttributeError, TimeoutError, OSError):
            return self.responder(400, {'error': 'Prompt invalido o superior a 16000 caracteres'})
        status, data = consultar(prompt, cap)
        self.responder(status, data)
        print(f'Groq: HTTP {status} | consultas de esta sesion: {calls}', flush=True)


if __name__ == '__main__':
    if not os.environ.get('GROQ_API_KEY', '').strip():
        raise SystemExit('Falta GROQ_API_KEY en esta sesion de PowerShell.')
    with HTTPServer((HOST, PORT), Puente) as server:
        print(f'PUENTE SIC ACTIVO: http://{HOST}:{PORT}', flush=True)
        print('Version 2 | Cliente PowerShell | Sin reintentos automaticos ante 403.', flush=True)
        print('Ctrl+C para detener. No cierres esta ventana durante el uso.', flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            print('\nPuente detenido.')
