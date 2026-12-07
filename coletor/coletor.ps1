<#
  Monitor Legislativo – Câmara Municipal de Porto Alegre
  Coletor diário: lê os processos em tramitação no site da Câmara, detecta alterações
  (novos processos, novos documentos, novas tramitações, mudança de situação, votações),
  classifica a relevância para a PGM e gera os dados do painel (painel\dados.js).

  Uso:
    powershell -ExecutionPolicy Bypass -File coletor.ps1                 # coleta completa
    powershell -ExecutionPolicy Bypass -File coletor.ps1 -SoReclassificar # só reaplica regras (sem internet)
    powershell -ExecutionPolicy Bypass -File coletor.ps1 -Limite 20       # teste com 20 processos
    powershell -ExecutionPolicy Bypass -File coletor.ps1 -SoTextos        # só baixa/extrai textos pendentes dos documentos

  Texto integral: o texto dos documentos (exceto pareceres) é extraído uma única vez e guardado em
  dados\textos\. As regras com "padrao_texto" em config\regras-pgm.json são aplicadas a esse texto.
#>
param(
  [switch]$SoReclassificar,
  [switch]$SoTextos,
  [switch]$SemTextos,
  [int]$Limite = 0,
  [int]$PausaMs = 150
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Web.Extensions

$Raiz      = Split-Path -Parent $PSScriptRoot
$DirDados  = Join-Path $Raiz 'dados'
$DirHist   = Join-Path $DirDados 'historico'
$DirLogs   = Join-Path $DirDados 'logs'
$ArqEstado = Join-Path $DirDados 'estado.json'
$ArqRegras = Join-Path $Raiz 'config\regras-pgm.json'
$ArqJs     = Join-Path $Raiz 'painel\dados.js'
$ArqJsTxt  = Join-Path $Raiz 'painel\textos.js'
$DirTextos = Join-Path $DirDados 'textos'
$Base      = 'https://www.camarapoa.rs.gov.br'
. (Join-Path $PSScriptRoot 'pdf-texto.ps1')
foreach ($d in @($DirDados, $DirHist, $DirLogs, $DirTextos)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null } }

# horário de Brasília, inclusive quando roda em servidores em UTC (GitHub Actions)
try { $AgoraDt = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::UtcNow, 'E. South America Standard Time') }
catch { $AgoraDt = [DateTime]::UtcNow.AddHours(-3) }
$Hoje    = $AgoraDt.ToString('yyyy-MM-dd')
$Agora   = $AgoraDt.ToString('yyyy-MM-dd HH:mm')
$ArqLog  = Join-Path $DirLogs "coleta-$Hoje.log"
$Utf8    = New-Object System.Text.UTF8Encoding($false)
$Json    = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$Json.MaxJsonLength = [int]::MaxValue
$Json.RecursionLimit = 100

function Log([string]$msg) {
  $linha = "[{0}] {1}" -f (Get-Date).ToString('HH:mm:ss'), $msg
  Write-Host $linha
  [IO.File]::AppendAllText($ArqLog, $linha + "`r`n", $Utf8)
}

# ---------------------------------------------------------------- utilidades de texto
function Normalizar([string]$s) {
  if (-not $s) { return '' }
  $s = $s -replace '[ºª°]', ' '
  $f = $s.ToUpperInvariant().Normalize([Text.NormalizationForm]::FormD)
  $sb = New-Object Text.StringBuilder
  foreach ($ch in $f.ToCharArray()) {
    if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [Globalization.UnicodeCategory]::NonSpacingMark) { [void]$sb.Append($ch) }
  }
  return ($sb.ToString() -replace '[–—]', '-' -replace '\s+', ' ').Trim()
}
function Limpar([string]$html) {
  if ($null -eq $html) { return '' }
  $t = $html -replace '<br\s*/?>', ' ' -replace '<[^>]+>', ''
  return ([Net.WebUtility]::HtmlDecode($t) -replace '\s+', ' ').Trim()
}
function DataIso([string]$br) {
  if ($br -match '(\d{2})/(\d{2})/(\d{4})') { return "$($Matches[3])-$($Matches[2])-$($Matches[1])" }
  return ''
}
function Trecho([string]$html, [string]$inicio, [string]$fim) {
  $i = $html.IndexOf($inicio); if ($i -lt 0) { return '' }
  $j = $html.IndexOf($fim, $i + $inicio.Length); if ($j -lt 0) { $j = $html.Length }
  return $html.Substring($i, $j - $i)
}
function Linhas([string]$tabela) {
  $rows = @()
  $corpo = Trecho $tabela '<tbody' '</tbody>'
  foreach ($tr in [regex]::Matches($corpo, '(?s)<tr[^>]*>(.*?)</tr>')) {
    $cells = @([regex]::Matches($tr.Groups[1].Value, '(?s)<td[^>]*>(.*?)</td>') | ForEach-Object { Limpar $_.Groups[1].Value })
    if ($cells.Count -gt 0) { $rows += ,$cells }
  }
  return ,$rows
}

function TipoDocumento([string]$titulo) {
  $n = Normalizar $titulo
  if ($n -match 'PARECER PREVIO') { return 'Parecer prévio (Procuradoria da Câmara)' }
  if ($n -match 'PARECER CONJUNTO') { return 'Parecer conjunto de comissões' }
  if ($n -match 'PARECER') {
    if ($n -match '\b(CCJ|CEFOR|CUTHAB|CECE|COSMAM|CEDECONDH|CDCH|CEDECON|CECONT|CSPM|COMISSAO ESPECIAL|COMISSAO ESP)\b') { return "Parecer de comissão – $($Matches[1])" }
    if ($n -match 'PROCURADORIA') { return 'Parecer da Procuradoria da Câmara' }
    return 'Parecer'
  }
  if ($n -match 'SUBEMENDA') { return 'Subemenda' }
  if ($n -match 'EMENDA') { return 'Emenda' }
  if ($n -match 'SUBSTITUTIVO') { return 'Substitutivo' }
  if ($n -match 'MENSAGEM RETIFICATIVA') { return 'Mensagem retificativa' }
  if ($n -match 'VETO') { return 'Veto' }
  if ($n -match 'REDACAO FINAL|^RF\b') { return 'Redação final' }
  if ($n -match 'EXPOSICAO DE MOTIVOS') { return 'Exposição de motivos' }
  if ($n -match 'REQUERIMENTO') { return 'Requerimento' }
  if ($n -match 'OFICIO') { return 'Ofício' }
  if ($n -match '^LEI\b|^LC\b|AUTOGRAFO') { return 'Lei / Autógrafo' }
  if ($n -match 'PROJETO') { return 'Projeto' }
  if ($n -match 'DILIGENCIA|INFORMAC') { return 'Diligência / Informações' }
  return 'Outro documento'
}

function Natureza([string]$ementa) {
  $n = Normalizar $ementa
  $mapa = [ordered]@{
    '^(ALTERA|INCLUI|ACRESCENTA|DA NOVA REDACAO|MODIFICA|ALTERAM)' = 'Alteração de lei vigente'
    '^REVOGA' = 'Revogação de lei'
    '^(INSTITUI|CRIA|ESTABELECE|IMPLANTA)' = 'Instituição / criação'
    '^(DISPOE|REGULAMENTA|DISCIPLINA|NORMATIZA)' = 'Disciplina de matéria'
    '^(AUTORIZA)' = 'Autorização ao Executivo'
    '^(DENOMINA|DA DENOMINACAO|DESIGNA)' = 'Denominação de logradouro/próprio'
    '^(DECLARA)' = 'Declaração (utilidade pública e afins)'
    '^(CONCEDE|OUTORGA|CONFERE)' = 'Concessão de título/honraria/benefício'
    '^(ABRE|ESTIMA|ORCA)' = 'Matéria orçamentária'
  }
  foreach ($k in $mapa.Keys) { if ($n -match $k) { return $mapa[$k] } }
  return 'Outra'
}

# ---------------------------------------------------------------- regras de relevância
$Cfg = $Json.DeserializeObject([IO.File]::ReadAllText($ArqRegras, $Utf8))
# Converte um padrão escrito para a ementa (palavras separadas por um espaço) em padrão para o texto
# integral, onde as palavras podem estar separadas por quebras de linha ou vários espaços.
function PadraoParaTexto([string]$padrao) {
  $sb = New-Object Text.StringBuilder; $colchete = $false; $esc = $false
  foreach ($c in $padrao.ToCharArray()) {
    if ($esc) { [void]$sb.Append($c); $esc = $false; continue }
    if ($c -eq '\') { [void]$sb.Append($c); $esc = $true; continue }
    if ($c -eq '[') { $colchete = $true } elseif ($c -eq ']') { $colchete = $false }
    if ($c -eq ' ') { [void]$sb.Append($(if ($colchete) { '\s' } else { '\s+' })) } else { [void]$sb.Append($c) }
  }
  return $sb.ToString()
}
$RegrasCompiladas = @()
foreach ($r in $Cfg['regras']) {
  $rt = $null
  if ($r.ContainsKey('padrao_texto') -and $r['padrao_texto']) { $rt = [regex]::new($r['padrao_texto'], 'IgnoreCase, Singleline') }
  # regras de relação direta também são procuradas no texto integral dos documentos
  elseif ($r['nivel'] -eq 'direta') { $rt = [regex]::new((PadraoParaTexto $r['padrao']), 'IgnoreCase') }
  $RegrasCompiladas += @{ re = [regex]::new($r['padrao'], 'IgnoreCase'); reTexto = $rt; nivel = $r['nivel']; peso = [int]$r['peso']; motivo = $r['motivo'] }
}
$TemasCompilados = @()
foreach ($t in $Cfg['temas']) { $TemasCompilados += @{ re = [regex]::new($t['padrao'], 'IgnoreCase'); tema = $t['tema'] } }
$LimiarMedia = [int]$Cfg['limiar_media']

# ---------------------------------------------------------------- texto integral dos documentos
function DocComTexto($d) { return -not ([string]$d['tipo']).StartsWith('Parecer') }
$Md5 = [Security.Cryptography.MD5]::Create()
function ArqTexto($p, $d) {
  $h = -join ($Md5.ComputeHash([Text.Encoding]::UTF8.GetBytes([string]$d['u'])) | ForEach-Object { $_.ToString('x2') })
  return Join-Path (Join-Path $DirTextos ([string]$p['id'])) "$h.txt"
}
# Normalização que preserva o tamanho (posições batem com o texto original, para extrair trechos)
$MapaNorm = @{}
# versão compilada (muito mais rápida para textos longos); se a compilação falhar, usa a versão em PowerShell
$NormRapida = $false
try {
  if (-not ('NormTxt' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
public static class NormTxt {
  static char[] tab;
  static void Init() {
    tab = new char[65536];
    for (int i = 0; i < 65536; i++) {
      char c = (char)i; char n;
      if (i < 128) n = char.ToUpperInvariant(c);
      else if (char.IsSurrogate(c) || c == 'º' || c == 'ª' || c == '°' || char.IsWhiteSpace(c)) n = ' ';
      else {
        string d;
        try { d = c.ToString().Normalize(System.Text.NormalizationForm.FormD); } catch { d = c.ToString(); }
        n = char.ToUpperInvariant(d.Length > 0 ? d[0] : c);
      }
      tab[i] = n;
    }
  }
  public static string MesmoTamanho(string s) {
    if (tab == null) Init();
    char[] a = s.ToCharArray();
    for (int i = 0; i < a.Length; i++) a[i] = tab[a[i]];
    return new string(a);
  }
}
'@
  }
  $NormRapida = ([NormTxt]::MesmoTamanho('Ação º') -eq 'ACAO  ')
} catch { $NormRapida = $false }
function NormalizarMesmoTamanho([string]$s) {
  if ($NormRapida) { return [NormTxt]::MesmoTamanho($s) }
  $ch = $s.ToCharArray()
  for ($i = 0; $i -lt $ch.Length; $i++) {
    $c = $ch[$i]
    if ([int]$c -lt 128) { $ch[$i] = [char]::ToUpperInvariant($c); continue }
    $n = $MapaNorm[$c]
    if ($null -eq $n) {
      $f = $c
      if (-not [char]::IsSurrogate($c)) { try { $f = ([string]$c).Normalize([Text.NormalizationForm]::FormD)[0] } catch { } }
      $n = if ([char]::IsSurrogate($c)) { ' ' } elseif ('ºª°'.Contains($c)) { ' ' } elseif ([char]::IsWhiteSpace($c)) { ' ' } else { [char]::ToUpperInvariant($f) }
      $MapaNorm[$c] = $n
    }
    $ch[$i] = $n
  }
  return New-Object string(,$ch)
}
function Trecho2([string]$orig, [int]$ini, [int]$tam) {
  $a = [Math]::Max(0, $ini - 140); $b = [Math]::Min($orig.Length, $ini + $tam + 140)
  $t = ($orig.Substring($a, $b - $a) -replace '\s+', ' ').Trim()
  return $(if ($a -gt 0) { '…' } else { '' }) + $t + $(if ($b -lt $orig.Length) { '…' } else { '' })
}

function ObterTextos([array]$listaProcs) {
  $pend = New-Object Collections.ArrayList
  foreach ($p in $listaProcs) {
    if (-not $p['ativo']) { continue }
    if ($p['cat'] -eq 'arquivado' -or ($p['cat'] -eq 'aprovado' -and -not $p['aguardando'])) { continue }   # encerrados: sem texto integral
    foreach ($d in $p['docs']) { if ((DocComTexto $d) -and -not (Test-Path (ArqTexto $p $d))) { [void]$pend.Add(@($p, $d)) } }
  }
  if ($pend.Count -eq 0) { return }
  Log "Textos a extrair: $($pend.Count) documentos."
  # várias threads em paralelo (a extração é intensiva em CPU)
  $tarefa = {
    param($url, $arq, $lib, $pausa)
    . $lib
    Start-Sleep -Milliseconds $pausa
    try {
      [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
      $wc = New-Object Net.WebClient
      $wc.Headers['User-Agent'] = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) MonitorLegislativo/1.0'
      $bytes = $wc.DownloadData($url); $wc.Dispose()
      $txt = ''
      # arquivos muito grandes são anexos/relatórios com imagens (mapas, fotos): não vale a pena ler
      if ($bytes.Length -le 25MB) { try { $txt = TextoDeDocumento $bytes $url } catch { $txt = '' } }
      $txt = ($txt -replace "[ \t]+", ' ' -replace "(\r?\n\s*)+", "`n").Trim()
      $dir = Split-Path $arq -Parent; if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
      [IO.File]::WriteAllText($arq, $txt, (New-Object Text.UTF8Encoding($false)))
      if ($txt.Length -lt 40) { 'vazio' } else { 'ok' }
    } catch { "falha: $url : $($_.Exception.Message)" }
  }
  $threads = [Math]::Max(2, [Math]::Min(6, [Environment]::ProcessorCount))
  $pool = [RunspaceFactory]::CreateRunspacePool(1, $threads); $pool.Open()
  $lib = Join-Path $PSScriptRoot 'pdf-texto.ps1'
  $jobs = New-Object Collections.ArrayList
  foreach ($par in $pend) {
    $ps = [PowerShell]::Create(); $ps.RunspacePool = $pool
    [void]$ps.AddScript($tarefa).AddArgument([string]$par[1]['u']).AddArgument((ArqTexto $par[0] $par[1])).AddArgument($lib).AddArgument($PausaMs * $threads)
    [void]$jobs.Add(@{ ps = $ps; h = $ps.BeginInvoke(); arq = (ArqTexto $par[0] $par[1]); url = [string]$par[1]['u'] })
  }
  $n = 0; $ok = 0; $vazios = 0; $falhas = 0; $t0 = Get-Date
  foreach ($j in $jobs) {
    if (-not $j.h.AsyncWaitHandle.WaitOne(600000)) {
      # trava de segurança: documento que não terminou em 10 min é abandonado (não será tentado de novo)
      $j.ps.Stop(); $j.ps.Dispose(); $n++; $falhas++
      [IO.File]::WriteAllText($j.arq, '', $Utf8); Log "  tempo esgotado: $($j.url)"; continue
    }
    $r = @($j.ps.EndInvoke($j.h)); $j.ps.Dispose(); $n++
    $res = if ($r.Count) { [string]$r[-1] } else { 'falha: sem resposta' }
    if ($res -eq 'ok') { $ok++ } elseif ($res -eq 'vazio') { $vazios++ } else { $falhas++; if ($falhas -le 20) { Log "  $res" } }
    if ($n % 100 -eq 0) {
      $min = ((Get-Date) - $t0).TotalMinutes; $rest = ($pend.Count - $n) * $min / $n
      Log ("  ... {0} de {1} textos ({2:N0} min restantes)" -f $n, $pend.Count, $rest)
    }
  }
  $pool.Close(); $pool.Dispose()
  Log "Textos: $ok extraídos, $vazios sem texto (digitalizados/vazios), $falhas falhas (serão tentados de novo) – $threads threads."
  $script:ResTextos = @{ tentados = $pend.Count; ok = $ok; vazios = $vazios; falhas = $falhas }
}

function Classificar($p) {
  $titulos = @($p['docs'] | ForEach-Object { $_['t'] }) -join ' | '
  $texto = Normalizar ("$($p['ementa']) | $titulos")
  $score = 0; $direta = $false; $motivos = @()
  # textos integrais disponíveis
  $textos = @()
  foreach ($d in $p['docs']) {
    if (-not (DocComTexto $d)) { continue }
    $a = ArqTexto $p $d
    if (-not (Test-Path $a)) { $d['txt'] = ''; continue }
    $o = [IO.File]::ReadAllText($a, $Utf8)
    if ($o.Length -lt 40) { $d['txt'] = 'vazio'; continue }
    $d['txt'] = 'ok'
    $textos += ,@($d, $o, (NormalizarMesmoTamanho $o))
  }
  # relação de cada documento com a PGM: título (todas as regras) e texto integral (regras com padrão para texto)
  $porDoc = @{}
  foreach ($d in $p['docs']) {
    $tn = Normalizar $d['t']; $ms = @()
    foreach ($r in $RegrasCompiladas) { $m = $r.re.Match($tn); if ($m.Success) { $ms += @{ nivel = $r.nivel; motivo = $r.motivo; termo = $m.Value.Trim(); fonte = 'titulo' } } }
    $porDoc[[string]$d['u']] = $ms
  }
  foreach ($tx in $textos) {
    $u = [string]$tx[0]['u']; $ms = @($porDoc[$u])
    foreach ($r in $RegrasCompiladas) {
      if (-not $r.reTexto -or @($ms | Where-Object { $_.motivo -eq $r.motivo }).Count) { continue }
      $mt = $r.reTexto.Match($tx[2])
      if ($mt.Success) {
        $ms += @{ nivel = $r.nivel; motivo = $r.motivo; termo = ($tx[1].Substring($mt.Index, $mt.Length) -replace '\s+', ' ').Trim(); fonte = 'texto'; trecho = (Trecho2 $tx[1] $mt.Index $mt.Length) }
      }
    }
    $porDoc[$u] = $ms
  }
  foreach ($r in $RegrasCompiladas) {
    $m = $r.re.Match($texto)
    $achou = $null
    if ($m.Success) { $achou = @{ motivo = $r.motivo; termo = $m.Value.Trim(); nivel = $r.nivel; fonte = 'ementa' } }
    elseif ($r.reTexto) {
      foreach ($tx in $textos) {
        $mk = @($porDoc[[string]$tx[0]['u']] | Where-Object { $_.motivo -eq $r.motivo -and $_.fonte -eq 'texto' }) | Select-Object -First 1
        if ($mk) { $achou = @{ motivo = $r.motivo; termo = $mk.termo; nivel = $r.nivel; fonte = 'texto'; doc = $tx[0]['t']; url = $tx[0]['u']; trecho = $mk.trecho }; break }
      }
    }
    if ($achou) {
      $score += $r.peso
      if ($r.nivel -eq 'direta') { $direta = $true }
      $motivos += $achou
    }
  }
  foreach ($d in $p['docs']) {
    $ms = @($porDoc[[string]$d['u']])
    if ($ms.Count) {
      $d['pgm'] = @{ n = $(if (@($ms | Where-Object { $_.nivel -eq 'direta' }).Count) { 'alta' } else { 'media' })
                     m = @($ms | ForEach-Object { $x = @{ motivo = $_.motivo; termo = $_.termo; fonte = $_.fonte }; if ($_.trecho) { $x['trecho'] = $_.trecho }; $x }) }
    } elseif ($d.ContainsKey('pgm')) { [void]$d.Remove('pgm') }
  }
  $nivel = if ($direta) { 'alta' } elseif ($score -ge $LimiarMedia) { 'media' } elseif ($score -gt 0) { 'baixa' } else { 'nenhuma' }
  $p['relev'] = @{ nivel = $nivel; score = $score; motivos = $motivos }
  $textoEmenta = Normalizar $p['ementa']
  $p['temas'] = @($TemasCompilados | Where-Object { $_.re.IsMatch($textoEmenta) } | ForEach-Object { $_.tema })
  $p['natureza'] = Natureza $p['ementa']
}

# ---------------------------------------------------------------- acesso ao site
function Baixar([string]$url, [switch]$Xhr) {
  for ($tent = 1; $tent -le 4; $tent++) {
    try {
      $wc = New-Object Net.WebClient
      $wc.Encoding = [Text.Encoding]::UTF8
      $wc.Headers['User-Agent'] = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) MonitorLegislativo/1.0'
      if ($Xhr) { $wc.Headers['X-Requested-With'] = 'XMLHttpRequest'; $wc.Headers['Accept'] = 'text/javascript' }
      else { $wc.Headers['Accept'] = 'text/html' }
      $s = $wc.DownloadString($url)
      $wc.Dispose()
      return $s
    } catch {
      if ($tent -eq 4) { throw "Falha ao baixar $url : $($_.Exception.Message)" }
      Start-Sleep -Seconds (3 * $tent)
    }
  }
}

function ListarEmTramitacao {
  $ids = [ordered]@{}
  $pagina = 1
  while ($true) {
    $raw = Baixar "$Base/processos?andamento=em_tramitacao&page=$pagina" -Xhr
    $c = $raw -replace '\\"', '"' -replace '\\/', '/' -replace '\\n', "`n"
    $sec = Trecho $c '<section class="ui relaxed items">' '</section>'
    $ms = [regex]::Matches($sec, 'href="/processos/(\d+)">([^<]+)</a>')
    if ($ms.Count -eq 0) { break }
    foreach ($m in $ms) { $ids[$m.Groups[1].Value] = (Limpar $m.Groups[2].Value) }
    if ($pagina -eq 1 -and $c -match 'de\s+(?:<[^>]+>)?\s*(\d+)\s*(?:</[^>]+>)?\s*no total') { Log "Site informa $($Matches[1]) processos em tramitação." }
    if ($c -notmatch 'rel="next"') { break }
    $pagina++
    Start-Sleep -Milliseconds $PausaMs
    if ($pagina -gt 200) { break }
  }
  return $ids
}

# O filtro "Somente em tramitação" do site é incompleto: deixa de fora, por exemplo, processos
# recém-protocolados (situação EM TRAMITACAO na Diretoria Legislativa), em Ordem do Dia ou com
# redação final. Por isso varremos também a listagem "Todos", por espécie (mais recentes primeiro),
# e acrescentamos os processos dos últimos anos cuja situação não seja de encerramento.
$TiposVarredura = 'PLL', 'PLCL', 'PLCE', 'PLE', 'PR', 'PELO', 'PDL'
$ReSituacaoEncerrada = '^ARQUIVAD|PARA ARQUIVAR|LEI CONFERIDA|VETO MANTIDO|RETIRAD|PREJUDICAD|REJEITAD|PROMULGAD|SANCIONAD|TRANSFORMAD|ENCERRAD|DEVOLVID|CANCELAD'
function ListarComplemento([int]$anoMin) {
  $r = [ordered]@{}
  $script:Encerrados = [ordered]@{}   # id -> data/hora da última tramitação (para só reler quando mudar)
  foreach ($t in $TiposVarredura) {
    $pagina = 1; $vistos = 0
    while ($true) {
      $raw = Baixar "$Base/processos?andamento=todos&tipo=$t&page=$pagina" -Xhr
      $c = $raw -replace '\\"', '"' -replace '\\/', '/' -replace '\\n', "`n"
      $sec = Trecho $c '<section class="ui relaxed items">' '</section>'
      $arts = [regex]::Matches($sec, '(?s)<article class="item">(.*?)</article>')
      if ($arts.Count -eq 0) { break }
      $antigos = 0
      foreach ($a in $arts) {
        $h = $a.Groups[1].Value
        if ($h -notmatch 'href="/processos/(\d+)">([^<]+)</a>') { continue }
        $id = $Matches[1]; $tit = Limpar $Matches[2]
        $ano = if ($tit -match 'PROC\.\s*\d+/(\d{2})\b') { 2000 + [int]$Matches[1] } else { 9999 }
        if ($ano -lt $anoMin) { $antigos++; continue }
        $vistos++
        $sit = if ($h -match '(?s)<span class="header">Situa\S*</span>\s*([^<]*)') { (Limpar $Matches[1]).ToUpperInvariant() } else { '' }
        # na listagem, os arquivados costumam vir com a situação em branco e localização "ARQ - SETOR DE ARQUIVO"
        $loc = if ($h -match 'pointing label">([^<]*)') { Normalizar (Limpar $Matches[1]) } else { '' }
        if (($sit -and (Normalizar $sit) -match $ReSituacaoEncerrada) -or (-not $sit -and $loc -match '^ARQ\b|ARQUIVO')) {
          $script:Encerrados[$id] = if ($h -match '<time datetime="([^"]+)"') { $Matches[1] } else { '' }
          continue
        }
        $r[$id] = $tit
      }
      if ($antigos -eq $arts.Count) { break }   # página inteira anterior ao período: fim desta espécie
      if ($c -notmatch 'rel="next"') { break }
      $pagina++
      Start-Sleep -Milliseconds $PausaMs
      if ($pagina -gt 400) { break }
    }
  }
  return $r
}

function LerProcesso([string]$id) {
  $h = Baixar "$Base/processos/$id"
  $p = @{ id = $id; url = "$Base/processos/$id" }
  if ($h -match '(?s)<h2 class="ui header">\s*PROC\.\s*N\S*\s*([\d/]+)\s*-\s*([A-Z]+)\s+([\d/]+)') {
    $p['proc'] = $Matches[1]; $p['tipo'] = $Matches[2]; $p['materia'] = "$($Matches[2]) $($Matches[3])"
  } elseif ($h -match '(?s)<h2 class="ui header">\s*PROC\.\s*N\S*\s*([\d/]+)') {
    $p['proc'] = $Matches[1]; $p['tipo'] = ''; $p['materia'] = ''
  } else { throw "Página do processo $id em formato inesperado" }
  $em = ''
  if ($h -match '(?s)<p class="ui sub header">(.*?)</p>') { $em = Limpar $Matches[1] }
  $p['sei'] = if ($em -match '^(\d{3}\.\d{5}/\d{4}-\d{2})') { $Matches[1] } else { '' }
  $p['ementa'] = ($em -replace '^\d{3}\.\d{5}/\d{4}-\d{2}\s*-?\s*', '').Trim()

  $dados = @{}
  foreach ($m in [regex]::Matches((Trecho $h 'data-tab="dados"><dl' '</dl>'), '(?s)<dt>(.*?)</dt>\s*<dd>(.*?)</dd>')) {
    $dados[(Normalizar (Limpar $m.Groups[1].Value)).TrimEnd(':')] = Limpar $m.Groups[2].Value
  }
  $p['abertura']    = DataIso $dados['DATA DA ABERTURA']
  $p['autores']     = $dados['AUTORES']
  $p['situacao']    = $dados['SITUACAO']
  $p['sitPlenaria'] = $dados['SITUACAO PLENARIA']
  $p['localizacao'] = $dados['LOCALIZACAO ATUAL']
  $p['ultTram']     = DataIso $dados['ULTIMA TRAMITACAO']

  $docs = @()
  $secDocs = Trecho $h 'data-tab="documentos"><ul' 'data-tab="votacoes"'
  foreach ($m in [regex]::Matches($secDocs, '(?s)<a target="_blank" href="([^"]+)">\s*<i class="icon attach"[^>]*></i>\s*<span>(.*?)</span>')) {
    $t = Limpar $m.Groups[2].Value
    $docs += @{ t = $t; u = [Net.WebUtility]::HtmlDecode($m.Groups[1].Value); tipo = (TipoDocumento $t) }
  }
  $p['docs'] = $docs

  $tram = @()
  foreach ($c in (Linhas (Trecho $h 'summary="Tramitações do Processo"' '</table>'))) {
    if ($c.Count -ge 4) { $tram += @{ setor = $c[0]; chegada = (DataIso $c[1]); saida = (DataIso $c[2]); situacao = $c[3] } }
  }
  $p['tram'] = $tram

  $vot = @()
  foreach ($c in (Linhas (Trecho $h 'id="votacoes"' '</table>'))) {
    if ($c.Count -ge 6) { $vot += @{ data = (DataIso $c[0]); titulo = $c[1]; sim = $c[2]; nao = $c[3]; abst = $c[4]; resultado = $c[5] } }
  }
  $p['vot'] = $vot
  return $p
}

# ---------------------------------------------------------------- estado anterior
$estado = $null
if (Test-Path $ArqEstado) { $estado = $Json.DeserializeObject([IO.File]::ReadAllText($ArqEstado, $Utf8)) }
$procs = @{}
$eventos = New-Object System.Collections.ArrayList
$cargaInicial = $true
if ($estado) {
  $cargaInicial = $false
  foreach ($p in $estado['processos']) { $procs[[string]$p['id']] = $p }
  foreach ($e in $estado['eventos']) { [void]$eventos.Add($e) }
}

function NovoEvento($p, [string]$tipo, [string]$desc, [string]$data, $extra) {
  $e = @{ data = $data; coleta = $Hoje; id = $p['id']; tipo = $tipo; desc = $desc }
  if ($extra) { foreach ($k in $extra.Keys) { $e[$k] = $extra[$k] } }
  [void]$eventos.Add($e)
}

function Comparar($novo, $antigo, [bool]$linhaBase = $cargaInicial) {
  $novo['primeiroVisto'] = if ($antigo) { $antigo['primeiroVisto'] } else { $Hoje }
  $novo['ativo'] = $true
  if ($linhaBase -and -not $antigo) {
    # Linha de base: sem histórico anterior. Registra como "recentes" as tramitações dos últimos 30 dias.
    $corte = (Get-Date).AddDays(-30).ToString('yyyy-MM-dd')
    foreach ($d in $novo['docs']) { $d['visto'] = '' }
    if ($novo['abertura'] -and $novo['abertura'] -ge $corte) {
      NovoEvento $novo 'novo_processo' "Processo aberto em $(([datetime]$novo['abertura']).ToString('dd/MM/yyyy'))" $novo['abertura'] @{ inicial = $true }
    }
    foreach ($t in $novo['tram']) {
      if ($t['chegada'] -and $t['chegada'] -ge $corte) {
        NovoEvento $novo 'nova_tramitacao' "$($t['setor']) – $($t['situacao'])" $t['chegada'] @{ inicial = $true }
      }
    }
    return
  }
  if (-not $antigo) {
    foreach ($d in $novo['docs']) { $d['visto'] = $Hoje }
    NovoEvento $novo 'novo_processo' "Novo processo em tramitação: $($novo['materia'])" $Hoje $null
    return
  }
  # documentos
  $vistos = @{}
  foreach ($d in $antigo['docs']) { $vistos[$d['u']] = $d['visto'] }
  foreach ($d in $novo['docs']) {
    if ($vistos.ContainsKey($d['u'])) { $d['visto'] = $vistos[$d['u']] }
    else {
      $d['visto'] = $Hoje
      NovoEvento $novo 'novo_documento' $d['t'] $Hoje @{ url = $d['u']; tipoDoc = $d['tipo'] }
    }
  }
  # tramitações
  $chaves = @{}
  foreach ($t in $antigo['tram']) { $chaves["$($t['setor'])|$($t['chegada'])|$($t['situacao'])"] = 1 }
  foreach ($t in $novo['tram']) {
    if (-not $chaves.ContainsKey("$($t['setor'])|$($t['chegada'])|$($t['situacao'])")) {
      NovoEvento $novo 'nova_tramitacao' "$($t['setor']) – $($t['situacao'])" $Hoje @{ chegada = $t['chegada'] }
    }
  }
  # situação
  if ($antigo['situacao'] -ne $novo['situacao']) {
    NovoEvento $novo 'mudanca_situacao' "Situação: $($antigo['situacao']) → $($novo['situacao'])" $Hoje $null
  }
  # votações
  $vchaves = @{}
  foreach ($v in $antigo['vot']) { $vchaves["$($v['data'])|$($v['titulo'])"] = 1 }
  foreach ($v in $novo['vot']) {
    if (-not $vchaves.ContainsKey("$($v['data'])|$($v['titulo'])")) {
      NovoEvento $novo 'nova_votacao' "$($v['titulo']) – $($v['resultado']) (Sim $($v['sim']), Não $($v['nao']))" $Hoje $null
    }
  }
}

# ---------------------------------------------------------------- execução
$inicio = Get-Date
$coletaReal = -not ($SoReclassificar -or $SoTextos)
if ($SoTextos) { Log "=== Extração de textos pendentes ===" }
if ($coletaReal) {
  Log "=== Início da coleta ($Agora) ==="
  $lista = ListarEmTramitacao
  Log "Listagem obtida: $($lista.Count) processos em tramitação."
  $anoMin = $AgoraDt.Year - 2
  $compl = ListarComplemento $anoMin
  $acrescidos = 0
  foreach ($id in $compl.Keys) { if (-not $lista.Contains($id)) { $lista[$id] = $compl[$id]; $acrescidos++ } }
  Log "Varredura complementar (espécies $($TiposVarredura -join ', '), desde $anoMin): +$acrescidos processos não exibidos pelo filtro do site. Total: $($lista.Count)."
  # trava de segurança: se o site devolver bem menos processos que antes, aborta (evita "saídas" falsas)
  $ativosAntes = @($procs.Values | Where-Object { $_['ativo'] }).Count
  if ($ativosAntes -gt 50 -and $lista.Count -lt ($ativosAntes * 0.5)) {
    throw "Listagem retornou $($lista.Count) processos (antes: $ativosAntes). Possível falha no site; coleta abortada para não gerar alterações falsas."
  }
  # na primeira varredura, os processos acrescidos entram como linha de base (sem gerar "novo projeto" falso)
  $baseComplemento = -not ($estado -and $estado['varreduraComplementar'])
  $alvo = @($lista.Keys)
  if ($Limite -gt 0) { $alvo = $alvo | Select-Object -First $Limite }
  $n = 0; $falhas = 0
  foreach ($id in $alvo) {
    $n++
    try {
      $novo = LerProcesso $id
      Comparar $novo $procs[$id] ($cargaInicial -or ($baseComplemento -and -not $procs.Contains($id)))
      $procs[$id] = $novo
    } catch {
      $falhas++
      Log "  ERRO no processo $id ($($lista[$id])): $($_.Exception.Message)"
    }
    if ($n % 50 -eq 0) { Log "  ... $n de $($alvo.Count) processos lidos" }
    Start-Sleep -Milliseconds $PausaMs
  }
  # processos que deixaram a lista de tramitação
  if ($Limite -eq 0) {
    foreach ($id in @($procs.Keys)) {
      $p = $procs[$id]
      if ($p['ativo'] -and -not $lista.Contains($id)) {
        # já se sabia encerrado (aprovado com norma ou arquivado): passa a "encerrado" sem gerar alteração
        $jaEncerrado = ($p['cat'] -eq 'arquivado') -or ($p['cat'] -eq 'aprovado' -and -not $p['aguardando'])
        if ($jaEncerrado) {
          $p['ativo'] = $false
          if ($script:Encerrados -and $script:Encerrados.Contains($id)) { $p['ultLista'] = $script:Encerrados[$id] }
          continue
        }
        try {
          $novo = LerProcesso $id
          $novo['primeiroVisto'] = $p['primeiroVisto']
          foreach ($d in $novo['docs']) { $d['visto'] = $Hoje }
          $old = @{}; foreach ($d in $p['docs']) { $old[$d['u']] = $d['visto'] }
          foreach ($d in $novo['docs']) { if ($old.ContainsKey($d['u'])) { $d['visto'] = $old[$d['u']] } }
          $novo['ativo'] = $false
          $procs[$id] = $novo
        } catch { $p['ativo'] = $false; $novo = $p }
        NovoEvento $novo 'saiu_tramitacao' "Deixou a lista de tramitação. Situação: $($novo['situacao']) / $($novo['sitPlenaria'])" $Hoje $null
        Start-Sleep -Milliseconds $PausaMs
      }
    }
  }
  Log "Leitura concluída: $n processos, $falhas falhas."
  # processos encerrados (aprovados/arquivados) desde $anoMin: guardados para as abas Aprovados e Arquivados.
  # Só são relidos quando a data da última tramitação muda na listagem.
  if ($Limite -eq 0) {
    $ne = 0; $fe = 0
    foreach ($id in @($script:Encerrados.Keys)) {
      if ($lista.Contains($id)) { continue }
      $ant = $procs[$id]
      if ($ant -and $ant['ativo']) { continue }   # tratado acima como "saiu de tramitação"
      $ult = $script:Encerrados[$id]
      if ($ant -and $ult -and $ant['ultLista'] -eq $ult) { continue }
      try {
        $novo = LerProcesso $id
        $novo['primeiroVisto'] = if ($ant) { $ant['primeiroVisto'] } else { $Hoje }
        $vis = @{}; if ($ant) { foreach ($d in $ant['docs']) { $vis[$d['u']] = $d['visto'] } }
        foreach ($d in $novo['docs']) { $d['visto'] = if ($vis.ContainsKey($d['u'])) { $vis[$d['u']] } else { '' } }
        $novo['ativo'] = $false
        $novo['ultLista'] = $ult
        $procs[$id] = $novo; $ne++
      } catch { $fe++; if ($fe -le 10) { Log "  ERRO no processo encerrado ${id}: $($_.Exception.Message)" } }
      if ($ne -gt 0 -and $ne % 100 -eq 0) { Log "  ... $ne processos encerrados lidos" }
      Start-Sleep -Milliseconds $PausaMs
    }
    Log "Encerrados (aprovados/arquivados desde $anoMin): $($script:Encerrados.Count) na listagem, $ne lidos/atualizados, $fe falhas."
  }
} elseif ($SoReclassificar) {
  Log "=== Reclassificação (sem coleta) ==="
}
if (-not $SoReclassificar -and -not $SemTextos) { ObterTextos @($procs.Values) }

# Desfecho: aprovado (com o número da lei/resolução, quando publicado), arquivado ou em tramitação
$ReNorma = '^(LEI COMPLEMENTAR|LEI|RESOLUCAO|DECRETO LEGISLATIVO|EMENDA A LEI ORGANICA)\s+N\S{0,2}\s*\d'
function Desfecho($p) {
  $lei = $null
  foreach ($d in $p['docs']) {
    $tn = Normalizar ([string]$d['t'])
    if ($tn -match $ReNorma -and $tn -notmatch 'ANEXO|AUTOGRAFO|MINUTA|PROJETO') {
      $t = ([string]$d['t'] -replace '\s+', ' ').Trim()
      if ($t -match '^(.*?\d[\d.]*\s*/\s*\d{2,4})') { $t = $Matches[1] }
      $lei = @{ t = $t; u = $d['u'] }
    }
  }
  $sit = Normalizar ([string]$p['situacao']); $plen = Normalizar ([string]$p['sitPlenaria'])
  $enc = $sit -match $ReSituacaoEncerrada
  $aprov = [bool]$lei -or ($plen -match 'APROVAD' -and $plen -notmatch 'REJEIT')
  $vetoTotal = @($p['docs'] | Where-Object { (Normalizar ([string]$_['t'])) -match '^VETO TOTAL' }).Count -gt 0
  $vetado = -not $lei -and ($sit -match 'VETO MANTIDO' -or ($vetoTotal -and $enc))
  if ($vetado) { $aprov = $false }
  $p['lei'] = $lei
  $p['cat'] = if ($aprov) { 'aprovado' } elseif ($enc -or $vetado) { 'arquivado' } else { 'tramitacao' }
  $p['aguardando'] = [bool]($aprov -and -not $lei -and -not $enc)   # aprovado, aguardando sanção/promulgação
  $p['desfecho'] = switch ($p['cat']) {
    'aprovado' {
      if ($lei) { "Aprovado – $($lei['t'])" }
      elseif ($p['aguardando']) { 'Aprovado – aguardando sanção/promulgação' }
      else { 'Aprovado – nº da norma não informado no site' }
    }
    'arquivado' {
      if ($vetado) { 'Vetado totalmente (veto mantido)' }
      elseif ($plen -match 'REJEIT') { 'Rejeitado em plenário' }
      elseif ($sit -match 'ART\.? ?108') { 'Arquivado (art. 108 do Regimento)' }
      elseif ($sit -match 'RETIRAD') { 'Retirado' }
      elseif ($sit -match 'PREJUDICAD') { 'Prejudicado' }
      else { 'Arquivado' }
    }
    default { '' }
  }
  # data do desfecho: última votação aprovada ou última tramitação
  $p['dataDesfecho'] = if ($p['cat'] -ne 'tramitacao') { [string]$p['ultTram'] } else { '' }
}

# classificação
foreach ($p in $procs.Values) {
  foreach ($d in $p['docs']) { if (-not $d['tipo']) { $d['tipo'] = TipoDocumento $d['t'] } }
  Classificar $p
  Desfecho $p
}

# limpa eventos antigos (mantém 1 ano)
$corteEv = (Get-Date).AddDays(-365).ToString('yyyy-MM-dd')
$eventosFinais = @($eventos | Where-Object { $_['data'] -ge $corteEv } | Sort-Object { $_['data'] } -Descending)
$novosHoje = @($eventosFinais | Where-Object { $_['coleta'] -eq $Hoje -and -not $_['inicial'] })

# ---------------------------------------------------------------- situação da atualização (quadro do painel)
$txOk = 0; $txVazio = 0; $txPend = 0
foreach ($p in $procs.Values) {
  if (-not $p['ativo']) { continue }
  if ($p['cat'] -eq 'arquivado' -or ($p['cat'] -eq 'aprovado' -and -not $p['aguardando'])) { continue }
  foreach ($d in $p['docs']) {
    if (-not (DocComTexto $d)) { continue }
    if ($d['txt'] -eq 'ok') { $txOk++ } elseif ($d['txt'] -eq 'vazio') { $txVazio++ } else { $txPend++ }
  }
}
$execucoes = New-Object Collections.ArrayList
if ($estado -and $estado['execucoes']) { foreach ($x in $estado['execucoes']) { [void]$execucoes.Add($x) } }
if (-not $SoReclassificar) {
  $rt = if ($script:ResTextos) { $script:ResTextos } else { @{ tentados = 0; ok = 0; vazios = 0; falhas = 0 } }
  [void]$execucoes.Insert(0, [ordered]@{
    inicio = $inicio.ToString('yyyy-MM-dd HH:mm'); fim = (Get-Date).ToString('yyyy-MM-dd HH:mm')
    tipo = if ($SoTextos) { 'textos' } else { 'coleta' }
    processos = if ($coletaReal) { $alvo.Count } else { 0 }
    falhasLeitura = if ($coletaReal) { $falhas } else { 0 }
    textosExtraidos = $rt.ok; textosVazios = $rt.vazios; falhasTextos = $rt.falhas
    semTextos = [bool]$SemTextos
  })
  while ($execucoes.Count -gt 20) { $execucoes.RemoveAt($execucoes.Count - 1) }
}
$status = [ordered]@{
  geradoEm = $Agora
  textosOk = $txOk; textosVazios = $txVazio; textosPendentes = $txPend
  horario = '09:00'; dias = 'segunda a sexta'
}

$saida = [ordered]@{
  versao        = 1
  status        = $status
  execucoes     = @($execucoes)
  ultimaColeta  = if (-not $coletaReal -and $estado) { $estado['ultimaColeta'] } else { $Agora }
  reclassificadoEm = $Agora
  inicioMonitoramento = if ($estado -and $estado['inicioMonitoramento']) { $estado['inicioMonitoramento'] } else { $Hoje }
  varreduraComplementar = [bool](($coletaReal -and $Limite -eq 0) -or ($estado -and $estado['varreduraComplementar']))
  processos     = @($procs.Values | Sort-Object { $_['ultTram'] } -Descending)
  eventos       = $eventosFinais
}
function Plano($o) {
  if ($null -eq $o) { return $null }
  $o = $o.psobject.BaseObject
  if ($o -is [string] -or $o -is [ValueType]) { return $o }
  if ($o -is [Collections.IDictionary]) {
    $d = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    foreach ($k in @($o.Keys)) { $v = Plano $o[$k]; if ($null -ne $v) { $v = $v.psobject.BaseObject }; $d[[string]$k] = $v }
    return $d
  }
  if ($o -is [Collections.IEnumerable]) {
    $l = New-Object 'System.Collections.Generic.List[object]'
    foreach ($x in $o) { $v = Plano $x; if ($null -eq $v) { $l.Add($null) } else { $l.Add($v.psobject.BaseObject) } }
    return ,$l
  }
  return [string]$o
}
$planoSaida = (Plano $saida).psobject.BaseObject
$jsonTxt = $Json.Serialize($planoSaida)
[IO.File]::WriteAllText($ArqEstado, $jsonTxt, $Utf8)
[IO.File]::WriteAllText($ArqJs, "window.DADOS = $jsonTxt;", $Utf8)

# índice do texto integral para a busca no painel (minúsculas, sem acentos), carregado sob demanda
$idx = New-Object 'System.Collections.Generic.Dictionary[string,object]'
foreach ($p in $procs.Values) {
  if (-not $p['ativo']) { continue }
  $partes = New-Object Collections.Generic.List[string]
  foreach ($d in $p['docs']) {
    if (-not (DocComTexto $d)) { continue }
    $a = ArqTexto $p $d
    if (Test-Path $a) { $o = [IO.File]::ReadAllText($a, $Utf8); if ($o.Length) { $partes.Add(((NormalizarMesmoTamanho $o).ToLowerInvariant() -replace '\s+', ' ')) } }
  }
  if ($partes.Count) { $idx[[string]$p['id']] = ($partes -join ' | ') }
}
[IO.File]::WriteAllText($ArqJsTxt, "window.TEXTOS = $($Json.Serialize($idx));", $Utf8)

if ($coletaReal) {
  [IO.File]::WriteAllText((Join-Path $DirHist "alteracoes-$Hoje.json"), $Json.Serialize((Plano $novosHoje).psobject.BaseObject), $Utf8)
}

$rel = @($procs.Values | Where-Object { $_['ativo'] -and $_['relev']['nivel'] -eq 'alta' }).Count
Log ("Concluído em {0:N0}s. Processos: {1} | Alterações registradas hoje: {2} | Relevância alta PGM: {3}" -f ((Get-Date) - $inicio).TotalSeconds, $procs.Count, $novosHoje.Count, $rel)
