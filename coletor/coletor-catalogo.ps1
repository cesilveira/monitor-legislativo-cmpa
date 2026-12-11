<#
  Monitor Legislativo – catálogo federal completo
  Guarda TODAS as proposições em tramitação na Câmara dos Deputados, no Senado Federal e no Congresso Nacional (espécies em
  config\federal.json) e as encerradas desde 'catalogo_encerradas_desde', detecta alterações e classifica a relevância.

  Fontes: arquivos anuais de dados abertos da Câmara (atualizados toda madrugada) e lista de processos do Senado.
  As matérias do Congresso Nacional (medidas provisórias, PLN, PDN, PRN e vetos) vêm na mesma lista do Senado,
  marcadas com a casa identificadora CN, e formam a casa 'cn'.
  Não lê os documentos de cada proposição: as que atendem às regras de relevância vão para dados\catalogo\pgm.json
  e são lidas em detalhe (documentos, tramitação e textos) pelo coletor-federal.ps1.

  Uso:
    powershell -ExecutionPolicy Bypass -File coletor-catalogo.ps1                  # coleta completa
    powershell -ExecutionPolicy Bypass -File coletor-catalogo.ps1 -SoReclassificar # só gera os arquivos do painel (sem internet)

  Colunas (dados\catalogo\<casa>-<ano>.txt, um vetor JSON por linha):
    0 id | 1 espécie | 2 número | 3 ano | 4 ementa | 5 autores | 6 situação | 7 órgão | 8 data do último andamento
    9 último andamento | 10 apresentação | 11 inteiro teor | 12 categoria (T tramitando, G aguarda sanção, A aprovada, X arquivada)
    13 norma gerada | 14 indexação | 15 temas (|) | 16 visto pela primeira vez | 17 código da matéria (Senado) | 18 documento do último andamento
#>
param([switch]$SoReclassificar)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Web.Extensions
Add-Type -Path (Join-Path $PSScriptRoot 'Catalogo.cs') -ReferencedAssemblies System.Web.Extensions
. (Join-Path $PSScriptRoot 'texto-comum.ps1')

$Raiz   = Split-Path -Parent $PSScriptRoot
$Dir    = Join-Path $Raiz 'dados\catalogo'
$DirLogs = Join-Path $Raiz 'dados\logs'
foreach ($d in @($Dir, $DirLogs)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }
try { $AgoraDt = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::UtcNow, 'E. South America Standard Time') }
catch { $AgoraDt = [DateTime]::UtcNow.AddHours(-3) }
$Hoje    = $AgoraDt.ToString('yyyy-MM-dd')
$Corte30 = $AgoraDt.AddDays(-30).ToString('yyyy-MM-dd')
$Corte90 = $AgoraDt.AddDays(-90).ToString('yyyy-MM-dd')
$ArqLog  = Join-Path $DirLogs "coleta-catalogo-$Hoje.log"
$ArqEv   = Join-Path $Dir 'eventos.txt'
$ArqInfo = Join-Path $Dir 'info.json'
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$Json = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$Json.MaxJsonLength = [int]::MaxValue
$ArqCD = 'https://dadosabertos.camara.leg.br/arquivos'
$ApiSF = 'https://legis.senado.leg.br/dadosabertos'

function Log([string]$msg) {
  $linha = "[{0}] {1}" -f (Get-Date).ToString('HH:mm:ss'), $msg
  Write-Host $linha
  [IO.File]::AppendAllText($ArqLog, $linha + "`r`n", $Utf8)
}
function Dia($s) { $s = [string]$s; if ($s.Length -ge 10) { return $s.Substring(0, 10) } return '' }
function Frase([string]$s) {
  $s = [Catalogo]::Limpo($s, 0); if (-not $s -or $s -cmatch '[a-z]') { return $s }
  $l = $s.ToLower(); return $l.Substring(0, 1).ToUpper() + $l.Substring(1)
}
function Conjunto($lista) { $h = New-Object 'System.Collections.Generic.HashSet[string]'; foreach ($x in $lista) { [void]$h.Add([string]$x) }; return ,$h }
$ReLei = [regex]'(LEI COMPLEMENTAR|LEI ORDINARIA|LEI|EMENDA CONSTITUCIONAL|DECRETO LEGISLATIVO|RESOLUCAO)\s*(N\.?\s*|NO\s*)?(\d{1,3}(?:\.\d{3})*|\d+)\s*(?:/|,?\s*DE\s*(?:\d{1,2}\s*DE\s*\w+\s*DE\s*)?)(\d{4})'
function Norma([string]$t) {
  $m = $ReLei.Match((NormalizarMesmoTamanho $t)); if (-not $m.Success) { return '' }
  $nome = @{ 'LEI COMPLEMENTAR' = 'Lei Complementar'; 'LEI ORDINARIA' = 'Lei'; 'LEI' = 'Lei'; 'EMENDA CONSTITUCIONAL' = 'Emenda Constitucional'; 'DECRETO LEGISLATIVO' = 'Decreto Legislativo'; 'RESOLUCAO' = 'Resolução' }[$m.Groups[1].Value]
  return "$nome nº $($m.Groups[3].Value)/$($m.Groups[4].Value)"
}

$Cfg = $Json.DeserializeObject([IO.File]::ReadAllText((Join-Path $Raiz 'config\federal.json'), $Utf8))
$EncDesde = [string]$Cfg['catalogo_encerradas_desde']
$LimiarMedia = [int]$Cfg['limiar_media']
$Regras = @(foreach ($r in $Cfg['regras']) { @{ re = [regex]::new($r['padrao'], 'IgnoreCase, Compiled'); nivel = $r['nivel']; peso = [int]$r['peso']; motivo = $r['motivo'] } })

# ---------------------------------------------------------------- dados anteriores
$casas = @('cd', 'sf', 'cn')
$antes = @{ cd = @{}; sf = @{}; cn = @{} }
foreach ($c in $casas) {
  foreach ($f in @(Get-ChildItem $Dir -Filter "$c-*.txt")) { foreach ($l in [Catalogo]::LerLinhas($f.FullName)) { $antes[$c][$l[0]] = $l } }
}
$eventos = New-Object 'System.Collections.Generic.List[string[]]'
foreach ($e in [Catalogo]::LerLinhas($ArqEv)) { if ($e[0] -ge $Corte90) { $eventos.Add($e) } }
$info = @{}; if (Test-Path $ArqInfo) { $info = $Json.DeserializeObject([IO.File]::ReadAllText($ArqInfo, $Utf8)) }
$atual = @{ cd = @{}; sf = @{}; cn = @{} }

# evento: data | coleta | id | tipo | descrição | inicial | documento
function Evento([string]$data, [string]$id, [string]$tipo, [string]$desc, [bool]$inicial, [string]$url) {
  if ($data -gt $Hoje) { $data = $Hoje }
  if ($data -lt $Corte90) { $data = $Hoje }   # andamento antigo lançado agora na base oficial
  $eventos.Add([string[]]@($data, $Hoje, $id, $tipo, [Catalogo]::Limpo($desc, 260), $(if ($inicial) { '1' } else { '' }), $url))
}
function Comparar([string]$casa, [string[]]$n, [bool]$primeira) {
  $id = "$casa-$($n[0])"; $a = $antes[$casa][$n[0]]
  $and = "$($n[7]) – $($n[9])".Trim(' ', '–')
  if (-not $a) {
    $n[16] = $Hoje
    if ($n[10] -ge $Corte30) { Evento $n[10] $id 'novo_processo' "Proposição apresentada em $(([datetime]$n[10]).ToString('dd/MM/yyyy'))" $primeira '' }
    if ($n[8] -ge $Corte30 -and $and -and $n[9]) { Evento $n[8] $id 'nova_tramitacao' $and $primeira $n[18] }
    return
  }
  $n[16] = $a[16]
  if ($n[9] -and ($a[8] -ne $n[8] -or $a[9] -ne $n[9])) { Evento $(if ($n[8]) { $n[8] } else { $Hoje }) $id 'nova_tramitacao' $and $false $n[18] }
  if ($a[6] -ne $n[6]) { Evento $Hoje $id 'mudanca_situacao' "Situação: $($a[6]) → $($n[6])" $false '' }
  if ('TG'.Contains($a[12]) -and -not 'TG'.Contains($n[12])) { Evento $Hoje $id 'saiu_tramitacao' "Encerrada a tramitação: $($n[6])" $false '' }
}

# ---------------------------------------------------------------- Câmara dos Deputados
$PrefCD = 'https://www.camara.leg.br/proposicoesWeb/prop_mostrarintegra?codteor='
function UrlCurta([string]$u) { if ($u.StartsWith($PrefCD)) { return $u.Substring($PrefCD.Length) } return $u }
function CategoriaCD([string]$sit) {
  if ($sit -match '^Transformad\w+ (em|na|no) (Norma|Lei|Emenda|Decreto|Resolu)') { return 'A' }
  if ($sit -match '^Aguardando (Sanção|Promulgação|Remessa à Sanção)') { return 'G' }
  if ($sit -match '^(Arquivad|Transformad|Devolvid|Retirad|Perdeu|Vetad|Prejudic|Rejeitad|Tramitação Finalizada|Desmembrad|Cancelad)') { return 'X' }
  return 'T'
}
function ColetarCD {
  $tipos = Conjunto $Cfg['catalogo_tipos_cd']
  $primeira = $antes.cd.Count -eq 0
  $anoAtual = $AgoraDt.Year; $falhas = 0
  foreach ($ano in 1988..$anoAtual) {
    $arqAno = Join-Path $Dir "cd-$ano.txt"
    try { $lista = [Catalogo]::Ler([Catalogo]::Baixar("$ArqCD/proposicoes/json/proposicoes-$ano.json", 5), 'siglaTipo', $tipos) }
    catch {
      $falhas++; $m = [string]$_.Exception.GetBaseException().Message; Log "  falha no arquivo de $ano da Câmara (dados anteriores mantidos): $($m.Substring(0, [Math]::Min(300, $m.Length)))"
      foreach ($l in [Catalogo]::LerLinhas($arqAno)) { if (-not $atual.cd.ContainsKey($l[0])) { $atual.cd[$l[0]] = $l } }
      continue
    }
    $doAno = New-Object 'System.Collections.Generic.Dictionary[string,string[]]'
    foreach ($p in $lista) {
      $id = [string]$p['id']; if ($atual.cd.ContainsKey($id)) { continue }
      $s = $p['ultimoStatus']; $sit = [Catalogo]::Limpo($s['descricaoSituacao'], 0); $data = Dia $s['data']
      $a = $antes.cd[$id]
      if (-not $sit) {
        # proposições antigas sem situação informada estão encerradas; as da legislatura atual ainda não foram despachadas
        if ($a) { $sit = $a[6] } elseif ([int]$p['ano'] -ge 2023 -and $s['descricaoTramitacao'] -notmatch 'Arquiv|Devolu|Retirad') { $sit = 'Situação não informada' } else { continue }
      }
      $cat = CategoriaCD $sit
      if ('AX'.Contains($cat) -and $data -lt $EncDesde) { continue }
      $desc = [Catalogo]::Limpo($s['descricaoTramitacao'], 0); $desp = [Catalogo]::Limpo($s['despacho'], 0)
      $and = if ($desp -and $desp -ne $desc) { "$desc – $desp" } else { $desc }
      $lei = if ($cat -eq 'A' -and $desp -match 'Transformad|Promulgad|Sancionad') { Norma $desp } else { '' }
      if (-not $lei -and $a) { $lei = $a[13] }
      $url = UrlCurta ([string]$s['url'])
      $doAno[$id] = [string[]]@($id, [string]$p['siglaTipo'], [string]$p['numero'], [string]$p['ano'], [Catalogo]::Limpo($p['ementa'], 1500), $(if ($a) { $a[5] } else { '' }),
        $sit, [string]$s['siglaOrgao'], $data, [Catalogo]::Limpo($and, 220), (Dia $p['dataApresentacao']), (UrlCurta ([string]$p['urlInteiroTeor'])), $cat, $lei,
        [Catalogo]::Limpo($p['keywords'], 900), $(if ($a) { $a[15] } else { '' }), '', '', $url)
    }
    # autores e temas ficam em arquivos separados; só são baixados quando há proposição nova ou nos anos recentes
    if ($doAno.Count -and ($ano -ge $anoAtual - 1 -or @($doAno.Values | Where-Object { -not $_[5] -and -not $antes.cd.ContainsKey($_[0]) }).Count)) {
      $ids = Conjunto $doAno.Keys
      try {
        $aut = @{}
        foreach ($x in [Catalogo]::Ler([Catalogo]::Baixar("$ArqCD/proposicoesAutores/json/proposicoesAutores-$ano.json", 4), 'idProposicao', $ids)) {
          $k = [string]$x['idProposicao']; if (-not $aut.ContainsKey($k)) { $aut[$k] = New-Object Collections.ArrayList }
          [void]$aut[$k].Add($x)
        }
        foreach ($k in $aut.Keys) {
          $l = @($aut[$k] | Sort-Object { [int]('0' + $_['ordemAssinatura']) })
          $nomes = @($l | Select-Object -First 4 | ForEach-Object { $n = [Catalogo]::Limpo($_['nomeAutor'], 0); if ($_['siglaPartidoAutor']) { "$n ($($_['siglaPartidoAutor'])/$($_['siglaUFAutor']))" } else { $n } })
          $doAno[$k][5] = ($nomes -join '; ') + $(if ($l.Count -gt 4) { " e outros ($($l.Count) autores)" } else { '' })
        }
      } catch { Log "  aviso: autores de $ano indisponíveis" }
      try {
        $tem = @{}
        foreach ($x in [Catalogo]::Ler([Catalogo]::Baixar("$ArqCD/proposicoesTemas/json/proposicoesTemas-$ano.json", 4), 'uriProposicao', $ids)) {
          $k = ([string]$x['uriProposicao'] -split '/')[-1]; $tem[$k] = $(if ($tem[$k]) { $tem[$k] + '|' } else { '' }) + [Catalogo]::Limpo($x['tema'], 0)
        }
        foreach ($k in $tem.Keys) { $doAno[$k][15] = $tem[$k] }
      } catch { Log "  aviso: temas de $ano indisponíveis" }
    }
    foreach ($n in $doAno.Values) { Comparar 'cd' $n $primeira; $atual.cd[$n[0]] = $n }
    [GC]::Collect()
  }
  if ($falhas -gt 5 -or $atual.cd.Count -lt $antes.cd.Count * 0.8 -or $atual.cd.Count -eq 0) { throw "leitura incompleta da Câmara dos Deputados ($($atual.cd.Count) proposições, $falhas arquivos com falha)" }
  Log "Câmara dos Deputados: $($atual.cd.Count) proposições no catálogo, $falhas arquivos com falha."
  return
}

# ---------------------------------------------------------------- Senado Federal
$PrefSF = 'https://legis.senado.gov.br/sdleg-getter/dadosabertos/documento/'
function LinhaSF($x) {
  if ([string]$x['identificacao'] -notmatch '^(\S+)\s+(\d+)(-\S+)?/(\d{4})') { return $null }
  $tipo = $Matches[1]; $num = $Matches[2]; $ano = $Matches[4]
  $casa = if ([string]$x['casaIdentificadora'] -eq 'CN') { 'cn' } else { 'sf' }
  if (-not (@{ sf = $TiposSF; cn = $TiposCN }[$casa]).Contains($tipo)) { return $null }
  $sit = Frase $x['situacaoAtual']; $norma = [Catalogo]::Limpo($x['normaGerada'], 0)
  $tram = [string]$x['tramitando'] -eq 'Sim'
  $cat = if ($norma) { 'A' } elseif ((NormalizarMesmoTamanho $sit) -match 'AGUARDANDO (SANCAO|PROMULGACAO)|REMETIDA A SANCAO|ENVIADA A SANCAO') { 'G' } elseif ($tram) { 'T' } else { 'X' }
  if ($tipo -eq 'VET') {
    # no veto, a "norma gerada" é a lei vetada: o veto segue em tramitação até ser mantido ou derrubado
    $cat = if ($tram) { 'T' } else { 'X' }
    if (-not $sit -or $sit -eq 'Transformada em norma jurídica') { $sit = if ($tram) { 'Em tramitação' } else { 'Veto deliberado' } }
  }
  if (-not $sit) { $sit = if ($norma) { 'Transformada em norma jurídica' } elseif ($tram) { 'Em tramitação' } else { 'Tramitação encerrada' } }
  $data = Dia $x['dataSituacaoAtual']; if (-not $data) { $data = Dia $x['dataDeliberacao'] }; if (-not $data) { $data = Dia $x['dataApresentacao'] }
  $doc = [string]$x['urlDocumento']; if ($doc.StartsWith($PrefSF)) { $doc = $doc.Substring($PrefSF.Length) }
  $script:CasaLinha = $casa
  return ,[string[]]@([string]$x['id'], $tipo, $num, $ano, [Catalogo]::Limpo($x['ementa'], 1500), [Catalogo]::Limpo($x['autoria'], 300), $sit, '', $data, $sit,
    (Dia $x['dataApresentacao']), $doc, $cat, $norma, [Catalogo]::Limpo($x['apelido'], 200), [Catalogo]::Limpo($x['tipoConteudo'], 0), '', [string]$x['codigoMateria'], '')
}
$TiposSF = Conjunto $Cfg['catalogo_tipos_sf']
$TiposCN = Conjunto $Cfg['catalogo_tipos_cn']
# Senado e Congresso Nacional vêm da mesma lista; cada linha vai para a casa indicada em CasaLinha
function ColetarSF {
  $primeira = @{ sf = $antes.sf.Count -eq 0; cn = $antes.cn.Count -eq 0 }
  $consultas = @('tramitando=S') + @(2019..$AgoraDt.Year | ForEach-Object { "tramitando=N&ano=$_" })
  foreach ($q in $consultas) {
    foreach ($x in [Catalogo]::Ler([Catalogo]::Baixar("$ApiSF/processo?$q", 5), '', $null)) {
      $n = LinhaSF $x; if (-not $n) { continue }
      $c = $script:CasaLinha; if ($atual.sf.ContainsKey($n[0]) -or $atual.cn.ContainsKey($n[0])) { continue }
      if ('AX'.Contains($n[12]) -and $n[8] -lt $EncDesde) { continue }
      $atual[$c][$n[0]] = $n
    }
  }
  # as que saíram da lista de tramitação e não apareceram entre as encerradas são consultadas uma a uma
  # matérias do Congresso que antes ficavam no Senado: passam para a casa 'cn' com o histórico (sem gerar "novidade")
  foreach ($id in @($atual.cn.Keys)) {
    if (-not $antes.cn.ContainsKey($id) -and $antes.sf.ContainsKey($id)) {
      $antes.cn[$id] = $antes.sf[$id]; [void]$antes.sf.Remove($id)
      foreach ($e in $eventos) { if ($e[2] -eq "sf-$id") { $e[2] = "cn-$id" } }
      $primeira.cn = $false
    }
  }
  foreach ($c in @('sf', 'cn')) {
    $sumidas = @($antes[$c].Keys | Where-Object { -not $atual.sf.ContainsKey($_) -and -not $atual.cn.ContainsKey($_) })
    if ($sumidas.Count -gt 400) { throw "leitura incompleta do Senado ($($sumidas.Count) proposições desapareceram da lista)" }
    foreach ($id in $sumidas) {
      $n = $null
      if ('TG'.Contains($antes[$c][$id][12])) { try { foreach ($x in [Catalogo]::Ler([Catalogo]::Baixar("$ApiSF/processo?idProcesso=$id", 2), '', $null)) { $n = LinhaSF $x } } catch { } }
      $atual[$c][$id] = if ($n) { $n } else { $antes[$c][$id] }
    }
  }
  if ($atual.sf.Count -eq 0) { throw 'a lista do Senado veio vazia' }
  # espécie ainda não coletada (por exemplo, vetos na primeira coleta do Congresso): entra como linha de base
  $tiposAntes = @{ sf = (Conjunto @($antes.sf.Values | ForEach-Object { $_[1] })); cn = (Conjunto @($antes.cn.Values | ForEach-Object { $_[1] })) }
  foreach ($c in @('sf', 'cn')) { foreach ($n in @($atual[$c].Values)) { if ($n[16] -eq '') { Comparar $c $n ($primeira[$c] -or -not $tiposAntes[$c].Contains($n[1])) } } }
  Log "Senado Federal: $($atual.sf.Count) proposições no catálogo. Congresso Nacional: $($atual.cn.Count)."
}

# ---------------------------------------------------------------- execução
$erro = 0
if ($SoReclassificar) {
  if ($antes.cd.Count + $antes.sf.Count + $antes.cn.Count -eq 0) { Log 'Catálogo federal ainda não coletado.'; exit 0 }
  $atual = $antes
} else {
  Log "=== Catálogo federal ($($AgoraDt.ToString('yyyy-MM-dd HH:mm'))) ==="
  $falhouSF = $false
  foreach ($c in $casas) {
    $marca = $eventos.Count
    try {
      if ($c -eq 'cd') { ColetarCD } elseif ($c -eq 'sf') { ColetarSF } elseif ($falhouSF) { throw 'a lista do Senado não pôde ser lida' }
      $grupos = @($atual[$c].Values | Group-Object { $_[3] })
      # arquivos de anos que ficaram sem proposições desta casa (por exemplo, matérias que passaram para o Congresso)
      foreach ($f in @(Get-ChildItem $Dir -Filter "$c-*.txt")) { if (-not ($grupos | Where-Object { "$c-$($_.Name).txt" -eq $f.Name })) { Remove-Item $f.FullName } }
      foreach ($g in $grupos) {
        $ord = [string[][]]@($g.Group | Sort-Object { [long]$_[0] })
        [Catalogo]::GravarLinhas((Join-Path $Dir "$c-$($g.Name).txt"), $ord)
      }
      $info[$c] = $AgoraDt.ToString('yyyy-MM-dd HH:mm')
    } catch {
      $erro = 2; Log "ERRO no catálogo ($c): $($_.Exception.GetBaseException().Message). Os dados anteriores foram mantidos."
      $eventos.RemoveRange($marca, $eventos.Count - $marca); $atual[$c] = $antes[$c]
      if ($c -eq 'sf') { $falhouSF = $true }
    }
  }
  [Catalogo]::GravarLinhas($ArqEv, $eventos)
  $pi = New-Object 'System.Collections.Generic.Dictionary[string,object]'; foreach ($k in $info.Keys) { $pi[[string]$k] = [string]$info[$k] }
  [IO.File]::WriteAllText($ArqInfo, $Json.Serialize($pi), $Utf8)
}

# ---------------------------------------------------------------- classificação e arquivos do painel
$pgm = @{ cd = @(); sf = @(); cn = @() }; $resumo = @()
foreach ($c in $casas) {
  $sb = New-Object Text.StringBuilder; $kw = New-Object Text.StringBuilder; $rl = New-Object Text.StringBuilder
  $nTram = 0; $n1 = $true; $k1 = $true; $r1 = $true
  foreach ($l in @($atual[$c].Values | Sort-Object { $_[8] } -Descending)) {
    if ('TG'.Contains($l[12])) { $nTram++ }
    if (-not $n1) { [void]$sb.Append(",`n") }; $n1 = $false
    # o painel recebe tudo, menos a indexação (arquivo à parte, carregado depois) e a data da primeira leitura
    [Catalogo]::Vetor($sb, [string[]]@($l[0..13] + $l[15] + $l[17] + $l[18]))
    if ($l[14]) { if (-not $k1) { [void]$kw.Append(",`n") }; $k1 = $false; [Catalogo]::Texto($kw, $l[0]); [void]$kw.Append(':'); [Catalogo]::Texto($kw, $l[14]) }
    $t = NormalizarMesmoTamanho "$($l[4]) | $($l[14])"; $score = 0; $direta = $false; $mot = @()
    foreach ($r in $Regras) {
      $m = $r.re.Match($t)
      if ($m.Success) { $score += $r.peso; if ($r.nivel -eq 'direta') { $direta = $true }; $mot += ,@([string]$r.motivo, $m.Value.Trim()) }
    }
    if ($mot.Count) {
      $nivel = if ($direta) { 'alta' } elseif ($score -ge $LimiarMedia) { 'media' } else { 'baixa' }
      if ($nivel -ne 'baixa' -and 'TG'.Contains($l[12])) { $pgm[$c] += $l[0] }
      if (-not $r1) { [void]$rl.Append(",`n") }; $r1 = $false
      [Catalogo]::Texto($rl, $l[0]); [void]$rl.Append(":[`"$nivel`",$score")
      foreach ($x in $mot) { [void]$rl.Append(','); [Catalogo]::Vetor($rl, [string[]]$x) }
      [void]$rl.Append(']')
    }
  }
  $ev = New-Object Text.StringBuilder; $e1 = $true
  foreach ($e in @($eventos | Where-Object { $_[2].StartsWith("$c-") })) { if (-not $e1) { [void]$ev.Append(",`n") }; $e1 = $false; [Catalogo]::Vetor($ev, $e) }
  $quando = [string]$info[$c]
  [IO.File]::WriteAllText((Join-Path $Raiz "painel\catalogo-$c.js"), "window.CATALOGO = { casa: `"$c`", coleta: `"$quando`", linhas: [`n$sb`n], relev: {`n$rl`n}, eventos: [`n$ev`n] };", $Utf8)
  [IO.File]::WriteAllText((Join-Path $Raiz "painel\catalogo-$c-indexacao.js"), "window.CATALOGO_INDEXACAO = {`n$kw`n};", $Utf8)
  $resumo += "`"$c`": $nTram"
  Log "Painel ($c): $($atual[$c].Count) proposições, $nTram em tramitação, $($pgm[$c].Count) de interesse da PGM."
}
[IO.File]::WriteAllText((Join-Path $Raiz 'painel\catalogo-resumo.js'), "window.CATALOGO_RESUMO = { $($resumo -join ', ') };", $Utf8)
if (-not $SoReclassificar) {
  $lista = foreach ($c in $casas) { "`"$c`":[$((@($pgm[$c]) | Sort-Object { [long]$_ }) -join ',')]" }
  [IO.File]::WriteAllText((Join-Path $Dir 'pgm.json'), "{$($lista -join ',')}", $Utf8)
}
exit $erro
