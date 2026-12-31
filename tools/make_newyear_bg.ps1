# The New Year theme's dashboard background: the Sol's RNG Aurora biome,
# dimmed, with still pixel fireworks over it.
#   powershell -NoProfile -File tools\make_newyear_bg.ps1
# Writes assets\themes\newyear.png (864 x 620). Not used at runtime.
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent $PSScriptRoot
$W = 864; $H = 620; $cell = 4

$src = [Drawing.Image]::FromFile("$root\assets\biomes\AURORA.png")
$bmp = New-Object Drawing.Bitmap $W, $H, ([Drawing.Imaging.PixelFormat]::Format24bppRgb)
$g = [Drawing.Graphics]::FromImage($bmp)
$g.InterpolationMode = 'HighQualityBicubic'
# fill the frame, cropping top and bottom evenly
$s = [Math]::Max($W / $src.Width, $H / $src.Height)
$dw = [int]($src.Width * $s); $dh = [int]($src.Height * $s)
$g.DrawImage($src, [int](($W - $dw) / 2), [int](($H - $dh) / 2), $dw, $dh)
$src.Dispose()
# dimmed so panels and text read on it
$g.FillRectangle((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(150, 10, 11, 26))), 0, 0, $W, $H)

function Add-Block($x, $y, $alpha, $colour, $size) {
    # snapped to the grid, so it stays pixel art
    $px = [Math]::Floor($x / $cell) * $cell; $py = [Math]::Floor($y / $cell) * $cell
    $b = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb($alpha, $colour))
    $g.FillRectangle($b, [int]$px, [int]$py, $size, $size)
    $b.Dispose()
}

$rnd = New-Object Random 41
function Next-Between([double]$lo, [double]$hi) { $lo + $rnd.NextDouble() * ($hi - $lo) }

# sparks thrown with uneven speeds, slowed by the air and pulled down; only the
# end of each path is drawn, brightest at the spark itself
# x, y, speed, sparks, steps, colour
foreach ($f in @(@(655, 440, 15, 95, 24, '#FFC65C'), @(720, 75, 10, 60, 17, '#FF7BA8'),
                 @(425, 40, 6, 34, 14, '#A8E6FF'), @(95, 395, 7, 30, 30, '#FFD98A'))) {
    $cx, $cy, $speed, $count, $steps = $f[0], $f[1], $f[2], $f[3], $f[4]
    $colour = [Drawing.ColorTranslator]::FromHtml($f[5])
    for ($i = 0; $i -lt $count; $i++) {
        $a = Next-Between 0 6.2832
        $z = Next-Between -1 1
        $v = [Math]::Sqrt(1 - $z * $z) * (Next-Between 0.75 1.08) * $speed
        $x = $cx; $y = $cy
        $vx = [Math]::Cos($a) * $v; $vy = [Math]::Sin($a) * $v
        $last = [int]($steps * (Next-Between 0.7 1.0))
        for ($n = 1; $n -le $last; $n++) {
            $vx *= 0.87; $vy = $vy * 0.87 + 0.34
            $x += $vx; $y += $vy
            $t = ($n - $last + 9) / 9
            if ($t -gt 0) { Add-Block $x $y ([int](25 + 200 * $t * $t)) $colour $cell }
        }
        if ($rnd.NextDouble() -lt 0.35) { Add-Block $x $y 235 ([Drawing.Color]::FromArgb(255, 246, 222)) $cell }
    }
}

$g.Dispose()
$bmp.Save("$root\assets\themes\newyear.png", [Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
"newyear.png $([int]((Get-Item "$root\assets\themes\newyear.png").Length / 1KB)) KB"

# the header logo: 12 frames of one pixel burst on the header colour (frame 0 =
# fully open, which also shows when animations are off)
$sizes = 1.0, 1.0, 0.95, 0.8, 0.6, 0.0, 0.2, 0.4, 0.55, 0.7, 0.85, 0.95
$colours = '#5FE1FF', '#FF7BD0', '#FFD45E'
for ($n = 0; $n -lt 12; $n++) {
    $bmp = New-Object Drawing.Bitmap 80, 80, ([Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.Clear([Drawing.ColorTranslator]::FromHtml('#0A0B16'))
    $k = $sizes[$n]
    if ($k -gt 0) {
        for ($i = 0; $i -lt 12; $i++) {
            $a = $i / 12 * 2 * [Math]::PI
            $c = [Drawing.ColorTranslator]::FromHtml($colours[$i % 3])
            foreach ($step in 0.45, 0.72, 1.0) {
                $d = 34 * $k * $step
                $alpha = [int](255 * [Math]::Min(1, 0.35 + $k * $step))
                $b = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb($alpha, $c))
                $g.FillRectangle($b, [int][Math]::Floor((40 + [Math]::Cos($a) * $d) / 6) * 6, [int][Math]::Floor((40 + [Math]::Sin($a) * $d) / 6) * 6, 6, 6)
                $b.Dispose()
            }
        }
    }
    $g.FillRectangle([Drawing.Brushes]::White, 36, 36, 9, 9)
    $g.Dispose()
    $bmp.Save("$root\assets\ui\newyear_$n.png", [Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
}
