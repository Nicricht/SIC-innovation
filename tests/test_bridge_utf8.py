"""Offline regression: UTF-8 provider response and usage through the real PS script."""
import importlib.util
import json
import pathlib
import shutil
import subprocess
import unittest
from unittest.mock import patch

PATH = pathlib.Path(__file__).resolve().parents[1] / "bridge" / "sic_puente_v2.py"
spec = importlib.util.spec_from_file_location("sic_bridge", PATH)
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)
PHRASE = "Información, opción y explicación"
USAGE = {"prompt_tokens": 90, "completion_tokens": 102, "total_tokens": 192}


class BridgeUTF8Tests(unittest.TestCase):
    def setUp(self):
        bridge.calls = 0

    def test_python_transport(self):
        response = {"status": 200, "respuesta": PHRASE, "usage": USAGE}
        fake = subprocess.CompletedProcess([], 0, json.dumps(response, ensure_ascii=False).encode("utf-8"), b"")
        with patch.object(bridge.shutil, "which", return_value="powershell.exe"), patch.object(bridge.subprocess, "run", return_value=fake) as call:
            status, data = bridge.consultar(PHRASE, 512)
            self.assertEqual(status, 200)
            self.assertEqual(data["respuesta"], PHRASE)
            self.assertEqual(data["usage"], USAGE)
            payload = json.loads(call.call_args.kwargs["input"].decode("ascii"))
            self.assertEqual(payload["messages"][0]["content"], PHRASE)
            self.assertEqual(payload["max_completion_tokens"], 512)
            self.assertIn("application/json; charset=utf-8", call.call_args.args[0][-1])
            self.assertIn("RawContentStream.ToArray()", call.call_args.args[0][-1])

    @unittest.skipUnless(shutil.which("powershell.exe"), "Windows PowerShell required")
    def test_real_powershell_offline_http_bytes(self):
        # Replace ONLY the network cmdlet, not the production encoding/parser.
        # All inputs and the HTTP response are synthetic. No keys or network.
        phrase = PHRASE
        fixture = json.dumps({"choices": [{"message": {"content": phrase}}], "usage": USAGE}, ensure_ascii=False)
        import base64
        encoded = base64.b64encode(fixture.encode("utf-8")).decode("ascii")
        stub = r"""
function Invoke-WebRequest {
    param($Uri,$Method,$Headers,$ContentType,$Body,[switch]$UseBasicParsing,$TimeoutSec,$ErrorAction)
    if ($Uri -cne 'https://api.groq.com/openai/v1/chat/completions' -or $ContentType -cne 'application/json; charset=utf-8' -or -not ($Body -is [byte[]])) { throw 'Invalid request contract' }
    $inputObject = [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json
    if ($inputObject.max_completion_tokens -ne 512) { throw 'Missing cap' }
    $raw = [Convert]::FromBase64String('FIXTURE')
    $stream = New-Object System.IO.MemoryStream
    $stream.Write($raw,0,$raw.Length)
    return [pscustomobject]@{StatusCode=200;RawContentStream=$stream}
}
""".replace("FIXTURE", encoded)
        real_run = subprocess.run
        def offline_run(args, **kwargs):
            return real_run(args[:-1] + [stub + args[-1]], **kwargs)
        with patch.object(bridge.subprocess, "run", side_effect=offline_run):
            status, data = bridge.consultar(phrase, 512)
        self.assertEqual(status, 200, data)
        self.assertEqual(data["respuesta"], phrase)
        self.assertEqual(data["usage"], USAGE)


if __name__ == "__main__":
    unittest.main()
