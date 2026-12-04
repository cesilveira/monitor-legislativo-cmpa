<#
  Extração de texto de documentos (PDF, DOCX, ODT, DOC) em PowerShell puro, sem programas externos.
  Objetivo: obter o texto das proposições para busca de termos (não preserva layout).
  PDFs digitalizados (somente imagem) não têm texto e retornam vazio.
#>
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$script:Latin1 = [Text.Encoding]::GetEncoding(28591)
$script:Cp1252 = [Text.Encoding]::GetEncoding(1252)
# Literais com tamanho limitado e grupos atômicos: um "(" sem fechamento não pode provocar varredura quadrática.
$script:ReToken = [regex]::new('(?<lit>\((?>\\[\s\S]|[^\\()]|\((?>\\[\s\S]|[^\\()]|\((?>\\[\s\S]|[^\\()]){0,1000}\)){0,1000}\)){0,3000}\))|(?<hex><[0-9A-Fa-f\s]{0,20000}>)|(?<name>/[^\s/\[\]()<>{}%]*)|(?<num>[-+]?(?:\d+\.?\d*|\.\d+))|(?<arr>[\[\]])|(?<dict><<|>>)|(?<op>[A-Za-z''"*]+)', 'Compiled', [TimeSpan]::FromSeconds(10))
$script:PrazoSegundos = 60

function Inflar([byte[]]$dados) {
  foreach ($pulo in 2, 0) {
    try {
      $ms = [IO.MemoryStream]::new($dados, $pulo, ($dados.Length - $pulo))
      $ds = [IO.Compression.DeflateStream]::new($ms, [IO.Compression.CompressionMode]::Decompress)
      $out = [IO.MemoryStream]::new()
      $ds.CopyTo($out); $ds.Dispose()
      if ($out.Length -gt 0) { return $out.ToArray() }
    } catch { }
  }
  return $null
}

function LerObjetosPdf([byte[]]$bytes) {
  $s = $script:Latin1.GetString($bytes)
  $objs = @{}
  foreach ($m in [regex]::Matches($s, '(?<![\d])(\d+)\s+(\d+)\s+obj\b')) {
    $num = [int]$m.Groups[1].Value
    $ini = $m.Index + $m.Length
    $fim = $s.IndexOf('endobj', $ini); if ($fim -lt 0) { $fim = $s.Length }
    $corpo = $s.Substring($ini, $fim - $ini)
    $o = @{ dict = $corpo; stream = $null }
    $ms = [regex]::Match($corpo, '>>\s*stream(?=\r?\n|\r)')
    if ($ms.Success) {
      $k = $ms.Index + $ms.Length - 6
      $dict = $corpo.Substring(0, $k)
      $p = $k + 6
      if ($p -lt $corpo.Length -and $corpo[$p] -eq "`r") { $p++ }
      if ($p -lt $corpo.Length -and $corpo[$p] -eq "`n") { $p++ }
      $e = $corpo.LastIndexOf('endstream'); if ($e -lt $p) { $e = $corpo.Length }
      $len = $e - $p
      if ($dict -match '/Length\s+(\d+)(?!\s+\d+\s+R)') { $l = [int]$Matches[1]; if ($l -le $len) { $len = $l } }
      $o.dict = $dict
      # imagens, fontes embutidas e metadados não têm texto: não descomprimir (é o que trava em PDFs grandes)
      $semTexto = $dict -match '/Subtype\s*/Image|/Length1|/Length2|/Length3|/Type\s*/(XRef|Metadata|EmbeddedFile)|/Subtype\s*/(Type1C|CIDFontType0C|OpenType|XML)|/DCTDecode|/JPXDecode|/CCITTFax|/JBIG2'
      if ($semTexto) { }
      elseif ($dict -match '/FlateDecode') { $dec = Inflar ($script:Latin1.GetBytes($corpo.Substring($p, $len))); if ($dec) { $o.stream = $script:Latin1.GetString($dec) } }
      elseif ($dict -notmatch '/Filter') { $o.stream = $corpo.Substring($p, $len) }
    }
    $objs[$num] = $o
  }
  # objetos guardados dentro de object streams (PDF 1.5+)
  foreach ($num in @($objs.Keys)) {
    $o = $objs[$num]
    if ($o.stream -and $o.dict -match '/Type\s*/ObjStm' -and $o.dict -match '/First\s+(\d+)') {
      $first = [int]$Matches[1]
      $cab = $o.stream.Substring(0, [Math]::Min($first, $o.stream.Length))
      $nums = @([regex]::Matches($cab, '\d+') | ForEach-Object { [int]$_.Value })
      for ($i = 0; $i + 1 -lt $nums.Count; $i += 2) {
        $ini = $first + $nums[$i + 1]
        $fim = if ($i + 3 -lt $nums.Count) { $first + $nums[$i + 3] } else { $o.stream.Length }
        if ($ini -lt $o.stream.Length -and $fim -gt $ini -and -not $objs.ContainsKey($nums[$i])) {
          $objs[$nums[$i]] = @{ dict = $o.stream.Substring($ini, $fim - $ini); stream = $null }
        }
      }
    }
  }
  return $objs
}

function LerCMap([string]$cm) {
  $mapa = @{}; $bytes = 1
  if ($cm -match '(?s)begincodespacerange\s*<([0-9A-Fa-f]+)>') { $bytes = [Math]::Max(1, [int]($Matches[1].Length / 2)) }
  foreach ($bloco in [regex]::Matches($cm, '(?s)beginbfchar(.*?)endbfchar')) {
    foreach ($m in [regex]::Matches($bloco.Groups[1].Value, '<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]*)>')) {
      $mapa[[Convert]::ToInt32($m.Groups[1].Value, 16)] = (HexUtf16 $m.Groups[2].Value)
    }
  }
  foreach ($bloco in [regex]::Matches($cm, '(?s)beginbfrange(.*?)endbfrange')) {
    foreach ($m in [regex]::Matches($bloco.Groups[1].Value, '<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(<[0-9A-Fa-f]*>|\[[^\]]*\])')) {
      $a = [Convert]::ToInt32($m.Groups[1].Value, 16); $b = [Convert]::ToInt32($m.Groups[2].Value, 16)
      if ($b - $a -gt 65535) { continue }
      $dest = $m.Groups[3].Value
      if ($dest.StartsWith('[')) {
        $lst = @([regex]::Matches($dest, '<([0-9A-Fa-f]*)>') | ForEach-Object { $_.Groups[1].Value })
        for ($c = $a; $c -le $b -and ($c - $a) -lt $lst.Count; $c++) { $mapa[$c] = (HexUtf16 $lst[$c - $a]) }
      } else {
        $h = $dest.Trim('<', '>')
        if ($h.Length -eq 0) { continue }
        $base = [Convert]::ToInt32($h.Substring([Math]::Max(0, $h.Length - 4)), 16)
        $pref = if ($h.Length -gt 4) { HexUtf16 $h.Substring(0, $h.Length - 4) } else { '' }
        for ($c = $a; $c -le $b; $c++) { $mapa[$c] = $pref + [char]($base + $c - $a) }
      }
    }
  }
  return @{ mapa = $mapa; bytes = $bytes }
}
function HexUtf16([string]$h) {
  $sb = New-Object Text.StringBuilder
  for ($i = 0; $i + 3 -lt $h.Length + 0; $i += 4) { [void]$sb.Append([char][Convert]::ToInt32($h.Substring($i, 4), 16)) }
  if ($h.Length -eq 2) { [void]$sb.Append([char][Convert]::ToInt32($h, 16)) }
  return $sb.ToString()
}

function BytesDeLiteral([string]$t) {
  # t sem os parênteses externos; trata escapes da especificação PDF
  $out = New-Object Collections.Generic.List[byte]
  for ($i = 0; $i -lt $t.Length; $i++) {
    $c = $t[$i]
    if ($c -ne '\') { $out.Add([byte][int]$c); continue }
    $i++; if ($i -ge $t.Length) { break }
    $n = $t[$i]
    switch -CaseSensitive ($n) {
      'n' { $out.Add(10) } 'r' { $out.Add(13) } 't' { $out.Add(9) } 'b' { $out.Add(8) } 'f' { $out.Add(12) }
      "`r" { if ($i + 1 -lt $t.Length -and $t[$i + 1] -eq "`n") { $i++ } }
      "`n" { }
      default {
        if ($n -ge '0' -and $n -le '7') {
          $oct = "$n"; while ($oct.Length -lt 3 -and $i + 1 -lt $t.Length -and $t[$i + 1] -ge '0' -and $t[$i + 1] -le '7') { $i++; $oct += $t[$i] }
          $out.Add([byte]([Convert]::ToInt32($oct, 8) -band 255))
        } else { $out.Add([byte][int]$n) }
      }
    }
  }
  return ,$out.ToArray()
}

function Decodificar([byte[]]$b, $fonte) {
  # devolve o texto e acumula em $script:LargTexto a largura (unid. de 1/1000) do trecho
  $script:LargTexto = 0
  $n = 1; $mapa = $null; $larg = $null
  if ($fonte) { $n = $fonte.bytes; $mapa = $fonte.mapa; $larg = $fonte.larg }
  $sb = New-Object Text.StringBuilder
  for ($i = 0; $i + $n - 1 -lt $b.Length; $i += $n) {
    $code = if ($n -eq 2) { ($b[$i] -shl 8) -bor $b[$i + 1] } else { [int]$b[$i] }
    $u = $null; if ($mapa -and $mapa.Count) { $u = $mapa[$code] }
    if ($null -ne $u) { [void]$sb.Append($u) } elseif ($n -eq 1) { [void]$sb.Append($script:Cp1252.GetString($b, $i, 1)) }
    $w = $null; if ($larg) { $w = $larg[$code] }
    if ($null -eq $w) { $w = if ($fonte -and $fonte.padrao) { $fonte.padrao } else { 500 } }
    $script:LargTexto += $w
  }
  return $sb.ToString()
}

function ResolverArray($objs, [string]$v) {
  # devolve o conteúdo textual de um array PDF, direto ou por referência
  if ($v -match '^\s*(\d+)\s+\d+\s+R') { $r = [int]$Matches[1]; if ($objs.ContainsKey($r)) { return $objs[$r].dict } return '' }
  return $v
}
function LerLarguras($objs, [string]$d) {
  $larg = @{}; $padrao = 500
  if ($d -match '/DW\s+(\d+)') { $padrao = [int]$Matches[1] }
  if ($d -match '(?s)/W\s*(\[(?:[^\[\]]|\[[^\]]*\])*\]|\d+\s+\d+\s+R)') {
    $w = ResolverArray $objs $Matches[1]
    $w = $w.Trim(); if ($w.StartsWith('[')) { $w = $w.Substring(1, $w.Length - 2) }
    $toks = [regex]::Matches($w, '\[[^\]]*\]|[-\d.]+')
    $i = 0
    while ($i -lt $toks.Count) {
      $c1 = [int][double]$toks[$i].Value
      if ($i + 1 -lt $toks.Count -and $toks[$i + 1].Value.StartsWith('[')) {
        $k = 0; foreach ($x in [regex]::Matches($toks[$i + 1].Value, '[-\d.]+')) { $larg[$c1 + $k] = [double]$x.Value; $k++ }
        $i += 2
      } elseif ($i + 2 -lt $toks.Count) {
        $c2 = [int][double]$toks[$i + 1].Value; $wv = [double]$toks[$i + 2].Value
        if ($c2 - $c1 -lt 70000) { for ($c = $c1; $c -le $c2; $c++) { $larg[$c] = $wv } }
        $i += 3
      } else { break }
    }
  }
  if ($d -match '/FirstChar\s+(\d+)' ) {
    $fc = [int]$Matches[1]
    if ($d -match '(?s)/Widths\s*(\[[^\]]*\]|\d+\s+\d+\s+R)') {
      $w = ResolverArray $objs $Matches[1]; $k = 0
      foreach ($x in [regex]::Matches($w, '[-\d.]+')) { $larg[$fc + $k] = [double]$x.Value; $k++ }
    }
  }
  return @{ larg = $larg; padrao = $padrao }
}

function TextoDePdf([byte[]]$bytes) {
  $prazo = (Get-Date).AddSeconds($script:PrazoSegundos)
  $objs = LerObjetosPdf $bytes
  # informações de cada objeto de fonte: mapa Unicode, bytes por código e larguras
  $infoFonte = @{}
  foreach ($num in $objs.Keys) {
    $d = $objs[$num].dict
    if ($d -notmatch '/Type\s*/Font\b' -and $d -notmatch '/ToUnicode') { continue }
    if ($d -match '/Subtype\s*/CIDFontType') { continue }
    $f = @{ mapa = $null; bytes = 1; larg = $null; padrao = 500 }
    if ($d -match '/ToUnicode\s+(\d+)\s+\d+\s+R') {
      $ref = [int]$Matches[1]
      if ($objs.ContainsKey($ref) -and $objs[$ref].stream) { $cm = LerCMap $objs[$ref].stream; $f.mapa = $cm.mapa; $f.bytes = $cm.bytes }
    }
    $dl = $d
    if ($d -match '/Subtype\s*/Type0') {
      $f.bytes = 2
      if ($d -match '/DescendantFonts\s*\[?\s*(\d+)\s+\d+\s+R') { $r = [int]$Matches[1]; if ($objs.ContainsKey($r)) { $dl = $objs[$r].dict } }
      elseif ($d -match '/DescendantFonts\s+(\d+)\s+\d+\s+R') { }
    }
    $l = LerLarguras $objs $dl
    $f.larg = $l.larg; $f.padrao = $l.padrao
    $infoFonte[$num] = $f
  }
  # nomes de recurso (/F1) -> fonte
  $fontes = @{}
  foreach ($o in $objs.Values) {
    foreach ($m in [regex]::Matches($o.dict, '(?s)/Font\s*(<<.*?>>|\d+\s+\d+\s+R)')) {
      $v = $m.Groups[1].Value
      if ($v -match '^(\d+)\s+\d+\s+R$') { $r = [int]$Matches[1]; $v = if ($objs.ContainsKey($r)) { $objs[$r].dict } else { '' } }
      foreach ($mm in [regex]::Matches($v, '/([^\s/\[\]()<>]+)\s+(\d+)\s+\d+\s+R')) {
        $r = [int]$mm.Groups[2].Value
        if ($infoFonte.ContainsKey($r)) { $fontes[$mm.Groups[1].Value] = $infoFonte[$r] }
      }
    }
  }
  # somente fluxos usados como conteúdo de página ou formulário (evita objetos órfãos/duplicados)
  $alvos = New-Object Collections.Generic.List[int]
  foreach ($num in @($objs.Keys | Sort-Object)) {
    $d = $objs[$num].dict
    if ($d -match '/Type\s*/Page\b' -and $d -match '/Contents\s*(\[[^\]]*\]|\d+\s+\d+\s+R)') {
      foreach ($r in [regex]::Matches($Matches[1], '(\d+)\s+\d+\s+R')) { $alvos.Add([int]$r.Groups[1].Value) }
    }
  }
  foreach ($num in @($objs.Keys | Sort-Object)) { if ($objs[$num].dict -match '/Subtype\s*/Form\b' -and -not $alvos.Contains($num)) { $alvos.Add($num) } }
  if ($alvos.Count -eq 0) { $alvos.AddRange([int[]]@($objs.Keys | Sort-Object)) }
  $sb = New-Object Text.StringBuilder
  $cont = 0
  try {
  foreach ($num in $alvos) {
    if ((Get-Date) -gt $prazo) { break }
    if (-not $objs.ContainsKey($num)) { continue }
    $o = $objs[$num]
    if (-not $o.stream) { continue }
    if ($o.dict -match '/Subtype\s*/Image|/Length1|/Length2|/Type\s*/(XRef|ObjStm|Metadata)|/Subtype\s*/(Type1C|CIDFontType0C|OpenType)') { continue }
    $st = $o.stream
    if ($st.IndexOf('BT') -lt 0 -or $st -match 'begincmap') { continue }
    $fonte = $null; $tam = 12.0
    # posição do texto: início da linha (lx,ly), posição corrente (cx), escala horizontal do Tm,
    # e fim/altura do último trecho desenhado (fimX, prevY) para decidir espaço/quebra de linha
    $lx = 0.0; $ly = 0.0; $cx = 0.0; $esc = 1.0; $fimX = $null; $prevY = $null
    $mover = {
      param($nx, $ny)
      if ($null -ne $fimX) {
        $lim = $tam * $esc
        if ([Math]::Abs($ny - $prevY) -gt 0.4 * $lim) { [void]$sb.Append("`n") }
        elseif (($nx - $fimX) -gt 0.15 * $lim -or ($nx - $fimX) -lt -0.5 * $lim) { [void]$sb.Append(' ') }
      }
    }
    $pilha = New-Object Collections.Generic.List[object]; $nums = New-Object Collections.Generic.List[double]
    $emArray = $false; $ultimoNome = $null
    foreach ($m in $script:ReToken.Matches($st)) {
      $cont++; if (($cont % 500) -eq 0 -and (Get-Date) -gt $prazo) { break }
      if ($m.Groups['lit'].Success) { $v = $m.Value; $pilha.Add((BytesDeLiteral $v.Substring(1, $v.Length - 2))) }
      elseif ($m.Groups['hex'].Success) {
        $h = $m.Value.Trim('<', '>') -replace '\s', ''; if ($h.Length % 2) { $h += '0' }
        $bb = New-Object byte[] ($h.Length / 2); for ($i = 0; $i -lt $bb.Length; $i++) { $bb[$i] = [Convert]::ToByte($h.Substring($i * 2, 2), 16) }
        $pilha.Add($bb)
      }
      elseif ($m.Groups['name'].Success) { $ultimoNome = $m.Value.Substring(1) }
      elseif ($m.Groups['num'].Success) { if ($emArray) { $pilha.Add([double]$m.Value) } else { $nums.Add([double]$m.Value) } }
      elseif ($m.Groups['arr'].Success) { if ($m.Value -eq '[') { $emArray = $true; $pilha.Clear() } else { $emArray = $false } }
      elseif ($m.Groups['op'].Success) {
        $op = $m.Value
        switch -CaseSensitive ($op) {
          'Tf' {
            $fonte = if ($ultimoNome -and $fontes.ContainsKey($ultimoNome)) { $fontes[$ultimoNome] } else { $null }
            if ($nums.Count) { $tam = [Math]::Abs($nums[$nums.Count - 1]); if ($tam -eq 0) { $tam = 1 } }
          }
          { $_ -ceq 'Tj' -or $_ -ceq "'" -or $_ -ceq '"' } {
            if ($_ -cne 'Tj') { [void]$sb.Append(' ') }
            if ($pilha.Count) {
              $x = $pilha[$pilha.Count - 1]
              if ($x -is [byte[]]) { [void]$sb.Append((Decodificar $x $fonte)); $cx += $script:LargTexto * $tam / 1000 * $esc; $fimX = $cx; $prevY = $ly }
            }
          }
          'TJ' {
            $tot = 0.0
            foreach ($x in $pilha) {
              if ($x -is [byte[]]) { [void]$sb.Append((Decodificar $x $fonte)); $tot += $script:LargTexto }
              elseif ($x -is [double]) { $tot -= $x; if ($x -lt -180) { [void]$sb.Append(' ') } }
            }
            $cx += $tot * $tam / 1000 * $esc; $fimX = $cx; $prevY = $ly
          }
          { $_ -ceq 'Td' -or $_ -ceq 'TD' } {
            if ($nums.Count -ge 2) {
              $nx = $lx + $nums[$nums.Count - 2] * $esc; $ny = $ly + $nums[$nums.Count - 1] * $esc
              & $mover $nx $ny
              $lx = $nx; $ly = $ny; $cx = $nx
            }
          }
          'Tm' {
            if ($nums.Count -ge 6) {
              $a = $nums[$nums.Count - 6]; $esc = [Math]::Abs($a); if ($esc -lt 0.0001) { $esc = [Math]::Abs($nums[$nums.Count - 5]); if ($esc -lt 0.0001) { $esc = 1 } }
              $nx = $nums[$nums.Count - 2]; $ny = $nums[$nums.Count - 1]
              & $mover $nx $ny
              $lx = $nx; $ly = $ny; $cx = $nx
            }
          }
          'T*' { [void]$sb.Append("`n"); $fimX = $null }
          'BT' { $lx = 0.0; $ly = 0.0; $cx = 0.0; $esc = 1.0 }
        }
        if (-not $emArray) { $pilha.Clear() }
        $nums.Clear()
      }
    }
    [void]$sb.Append("`n")
  }
  } catch { }   # tempo esgotado (regex ou prazo): devolve o texto lido até aqui
  return $sb.ToString()
}

function TextoDeZipXml([byte[]]$bytes, [string]$entrada) {
  $ms = [IO.MemoryStream]::new($bytes)
  $z = [IO.Compression.ZipArchive]::new($ms)
  try {
    $e = $z.GetEntry($entrada); if (-not $e) { return '' }
    $sr = New-Object IO.StreamReader($e.Open(), [Text.Encoding]::UTF8); $x = $sr.ReadToEnd(); $sr.Close()
    $x = $x -replace '</w:p>|</text:p>|<w:br/>|<w:tab/>', "`n" -replace '<[^>]+>', ''
    return [Net.WebUtility]::HtmlDecode($x)
  } finally { $z.Dispose() }
}

function TextoDeDocumento([byte[]]$bytes, [string]$nome) {
  $ext = [IO.Path]::GetExtension(($nome -split '\?')[0]).ToLowerInvariant()
  if ($bytes.Length -ge 4 -and $bytes[0] -eq 0x25 -and $bytes[1] -eq 0x50) { $ext = '.pdf' }   # %PDF
  switch ($ext) {
    '.pdf'  { return TextoDePdf $bytes }
    '.docx' { return TextoDeZipXml $bytes 'word/document.xml' }
    '.odt'  { return TextoDeZipXml $bytes 'content.xml' }
    '.doc'  {
      # Word 97-2003: recupera trechos legíveis (cp1252 e UTF-16), suficiente para busca de termos
      $a = [regex]::Matches($script:Cp1252.GetString($bytes), '[A-Za-zÀ-ÿ0-9 ,.;:()§º°ª\-/]{4,}') | ForEach-Object { $_.Value }
      $b = [regex]::Matches([Text.Encoding]::Unicode.GetString($bytes), '[A-Za-zÀ-ÿ0-9 ,.;:()§º°ª\-/]{4,}') | ForEach-Object { $_.Value }
      return (@($a) + @($b)) -join ' '
    }
    default { return '' }
  }
}
