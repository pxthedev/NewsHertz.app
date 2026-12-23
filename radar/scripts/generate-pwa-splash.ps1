# Telas de abertura do PWA no iPhone/iPad (apple-touch-startup-image).
# O iOS só usa a imagem quando o tamanho bate exatamente com o do aparelho.
# Gera web/splash/*.png e imprime as tags <link> do index.html. A marca é a mesma
# do <svg> em #splash no index.html (mesmas coordenadas, 192 pontos de lado).
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$screens = @(
    @(440, 956, 3), @(430, 932, 3), @(428, 926, 3), @(420, 912, 3), @(414, 896, 3),
    @(414, 896, 2), @(402, 874, 3), @(393, 852, 3), @(390, 844, 3), @(375, 812, 3),
    @(414, 736, 3), @(375, 667, 2),
    @(1032, 1376, 2), @(1024, 1366, 2), @(834, 1210, 2), @(834, 1194, 2),
    @(820, 1180, 2), @(810, 1080, 2), @(768, 1024, 2), @(744, 1133, 2)
)
$out = Join-Path (Split-Path -Parent $PSScriptRoot) 'web/splash'
New-Item -ItemType Directory -Force $out | Out-Null
foreach ($s in $screens) {
    $w = $s[0] * $s[2]; $h = $s[1] * $s[2]
    $bmp = [Drawing.Bitmap]::new($w, $h, [Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::FromArgb(9, 9, 11))
    $side = 192 * $s[2]
    $g.TranslateTransform(($w - $side) / 2, ($h - $side) / 2)
    $g.ScaleTransform($side / 512, $side / 512)
    $lime = [Drawing.Pen]::new([Drawing.Color]::FromArgb(212, 255, 58), 36)
    $white = [Drawing.Pen]::new([Drawing.Color]::FromArgb(244, 247, 255), 30)
    foreach ($p in $lime, $white) { $p.StartCap = 'Round'; $p.EndCap = 'Round'; $p.LineJoin = 'Round' }
    $g.DrawLines($lime, [Drawing.Point[]]@(
            [Drawing.Point]::new(143, 180), [Drawing.Point]::new(225, 256), [Drawing.Point]::new(143, 332)))
    $g.DrawLine($white, 281, 226, 369, 226)
    $g.DrawLine($white, 281, 306, 344, 306)
    $g.Dispose()
    $bmp.Save((Join-Path $out "${w}x${h}.png"), [Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    "  <link rel=`"apple-touch-startup-image`" href=`"splash/${w}x${h}.png`" media=`"(device-width: $($s[0])px) and (device-height: $($s[1])px) and (-webkit-device-pixel-ratio: $($s[2])) and (orientation: portrait)`">"
}
