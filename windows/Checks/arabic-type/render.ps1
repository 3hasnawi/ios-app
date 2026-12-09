param([Parameter(Mandatory)][string]$Root)
$ErrorActionPreference = 'Stop'
$Root = [IO.Path]::GetFullPath($Root)
Add-Type -AssemblyName PresentationCore,PresentationFramework,WindowsBase
$paper = [Windows.Media.Brushes]::White
$ink = [Windows.Media.Brushes]::Black
$folder = New-Item -ItemType Directory -Force (Join-Path $Root 'samples')
$arabic = [Globalization.CultureInfo]::GetCultureInfo('ar-IQ')
$words = @('الاستقطاعات','الرافدين / فرع الفلوجة','الرافدين / فرع الخالدية','تشرين الثاني 2026','سجل القيود','تبت نبت شيب')
$variant = 'variable'
$name = 'SF Arabic'
$base = [Uri]::new((Join-Path $Root $variant) + '\')
$family = [Windows.Media.FontFamily]::new($base,"./#$name")
foreach ($mode in 'Display','Ideal') {
    foreach ($weight in 'Normal','SemiBold') {
        $canvas = [Windows.Controls.Canvas]::new()
        $canvas.Width=450; $canvas.Height=$words.Count*60; $canvas.Background=$paper
        $fw = [Windows.FontWeightConverter]::new().ConvertFromString($weight)
        $typeface=[Windows.Media.Typeface]::new($family,[Windows.FontStyles]::Normal,$fw,[Windows.FontStretches]::Normal)
        $glyphs=$null
        if (!$typeface.TryGetGlyphTypeface([ref]$glyphs) -or !$glyphs.FontUri.LocalPath.StartsWith($Root,[StringComparison]::OrdinalIgnoreCase)) { throw "Missing $variant $weight face ($($glyphs.FontUri) in $Root)" }
        Write-Output "$variant $mode $weight : $($glyphs.FontUri) $($glyphs.Weight)"
        for ($i=0; $i -lt $words.Count; $i++) {
            $label=[Windows.Controls.TextBlock]::new()
            $label.FontFamily=$family; $label.FontWeight=$fw; $label.FontSize=if ($i -eq 0) {22} else {15}
            $label.FlowDirection='RightToLeft'; $label.Language=[Windows.Markup.XmlLanguage]::GetLanguage($arabic.Name)
            $label.Text=$words[$i]; $label.Foreground=$ink
            [Windows.Media.TextOptions]::SetTextFormattingMode($label,$mode)
            [Windows.Controls.Canvas]::SetRight($label,20); [Windows.Controls.Canvas]::SetTop($label,15+60*$i)
            [void]$canvas.Children.Add($label)
        }
        $size=[Windows.Size]::new($canvas.Width,$canvas.Height)
        $canvas.Measure($size); $canvas.Arrange([Windows.Rect]::new($size)); $canvas.UpdateLayout()
        $bmp=[Windows.Media.Imaging.RenderTargetBitmap]::new(450,$canvas.Height,96,96,[Windows.Media.PixelFormats]::Pbgra32)
        $bmp.Render($canvas)
        if ($mode -eq 'Ideal') {
            $stride = $bmp.PixelWidth * 4
            $pixels = [byte[]]::new($stride * $bmp.PixelHeight)
            $bmp.CopyPixels($pixels,$stride,0)
            for ($i=0; $i -lt $words.Count; $i++) {
                $inkCount = 0
                for ($y=0; $y -lt 60; $y++) {
                    $start = ($i * 60 + $y) * $stride
                    for ($x=0; $x -lt $bmp.PixelWidth; $x++) {
                        if ($pixels[$start + 4*$x] -ge 230) { continue }
                        $inkCount++
                        if ($y -lt 15 -or $y -gt 40 -or $x -gt 431) {
                            throw "Detached ink at ($x,$y) in $weight $($words[$i])"
                        }
                    }
                }
                if ($inkCount -lt 25) { throw "Empty sample: $weight $($words[$i])" }
            }
        }
        $png=[Windows.Media.Imaging.PngBitmapEncoder]::new()
        $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $file=[IO.File]::Create((Join-Path $folder.FullName "$variant-$mode-$weight.png"))
        try {$png.Save($file)} finally {$file.Dispose()}
    }
}
