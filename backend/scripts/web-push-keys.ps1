# Gera o par de chaves das notificações do PWA (VAPID) e mostra as linhas para o
# backend/.env. Gere uma vez só: trocar as chaves cancela as inscrições existentes.
$ErrorActionPreference = 'Stop'
function ConvertTo-Base64Url([byte[]]$Bytes) {
    [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}
$key = [Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
try {
    $p = $key.ExportParameters($true)
    "WEB_PUSH_PUBLIC_KEY=$(ConvertTo-Base64Url ([byte[]](, 4 + $p.Q.X + $p.Q.Y)))"
    "WEB_PUSH_PRIVATE_KEY=$(ConvertTo-Base64Url $p.D)"
} finally { $key.Dispose() }
