# Una sola consulta sintetica, independiente de Chrome.
# No imprime credenciales ni la respuesta textual del proveedor.
$payload = @{
    prompt = 'Prueba tecnica. Devuelve solo JSON: {"ok":true}'
    max_completion_tokens = 512
} | ConvertTo-Json -Compress

$inicio = Get-Date
$raw = $payload | curl.exe --noproxy "*" -sS `
    --connect-timeout 3 --max-time 115 `
    -H "Origin: https://innovacien.com" `
    -H "Content-Type: application/json" `
    --data-binary "@-" `
    -w "\n%{http_code}" `
    "http://127.0.0.1:8765/analizar" 2>$null

$r = [ordered]@{
    prueba = "sic-groq-22"
    salidaCurl = $LASTEXITCODE
    http = $null
    modeloCorrecto = $false
    respuestaValida = $false
    tokens = $null
}

if ($r.salidaCurl -eq 0 -and $raw) {
    $lineas = @($raw)
    $r.http = [int]$lineas[-1]

    if ($r.http -eq 200 -and $lineas.Count -gt 1) {
        try {
            $datos = ($lineas[0..($lineas.Count-2)] -join "`n") | ConvertFrom-Json
            $r.modeloCorrecto = $datos.modelo -eq "openai/gpt-oss-120b"
            $r.tokens = $datos.usage.total_tokens
            $r.respuestaValida = ($datos.respuesta | ConvertFrom-Json).ok -eq $true
        } catch {
            $r.respuestaValida = $false
        }
    }
}

$r.tiempoMs = [int]((Get-Date) - $inicio).TotalMilliseconds
$json = $r | ConvertTo-Json
$json
Set-Clipboard -Value $json
