<#
  Monitor Legislativo – coletor federal (Câmara dos Deputados e Senado Federal)
  Lê, pelas APIs de dados abertos das duas casas, as proposições da lista de acompanhamento e as
  encontradas pelas buscas de config\federal.json, detecta alterações (novas proposições, documentos,
  tramitações, mudança de situação), classifica a relevância para a PGM e gera painel\dados-federal.js.

  Uso:
    powershell -ExecutionPolicy Bypass -File coletor-federal.ps1                  # coleta completa
    powershell -ExecutionPolicy Bypass -File coletor-federal.ps1 -SoReclassificar # só reaplica as regras (sem internet)
    powershell -ExecutionPolicy Bypass -File coletor-federal.ps1 -SemTextos       # coleta sem extrair textos integrais

  Texto integral: o texto dos documentos (PDF) das proposições em tramitação ou da lista de acompanhamento
  é extraído uma única vez e guardado em dados\textos-federal\. As regras de relação direta são procuradas nele.
#>
param([switch]$SoReclassificar, [switch]$SemTextos, [int]$PausaMs = 100)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Web.Extensions

$Raiz      = Split-Path -Parent $PSScriptRoot
$DirDados  = Join-Path $Raiz 'dados'
$DirLogs   = Join-Path $DirDados 'logs'
$ArqEstado = Join-Path $DirDados 'estado-federal.json'
$ArqCfg    = Join-Path $Raiz 'config\federal.json'
$ArqJs     = Join-Path $Raiz 'painel\dados-federal.js'
$ArqJsTxt  = Join-Path $Raiz 'painel\textos-federal.js'
$DirTextos = Join-Path $DirDados 'textos-federal'
$ApiCD     = 'https://dadosabertos.camara.leg.br/api/v2'
$ApiSF     = 'https://legis.senado.leg.br/dadosabertos'
. (Join-Path $PSScriptRoot 'texto-comum.ps1')
foreach ($d in @($DirDados, $DirLogs, $DirTextos)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null } }

try { $AgoraDt = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::UtcNow, 'E. South America Standard Time') }
catch { $AgoraDt = [DateTime]::UtcNow.AddHours(-3) }
$Hoje  = $AgoraDt.ToString('yyyy-MM-dd')
$Agora = $AgoraDt.ToString('yyyy-MM-dd HH:mm')
$Corte30 = $AgoraDt.AddDays(-30).ToString('yyyy-MM-dd')
$ArqLog = Join-Path $DirLogs "coleta-federal-$Hoje.log"
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$Json = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$Json.MaxJsonLength = [int]::MaxValue
$Json.RecursionLimit = 100

function Log([string]$msg) {
  $linha = "[{0}] {1}" -f (Get-Date).ToString('HH:mm:ss'), $msg
  Write-Host $linha
  [IO.File]::AppendAllText($ArqLog, $linha + "`r`n", $Utf8)
}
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
function Dia($s) { $s = [string]$s; if ($s.Length -ge 10) { return $s.Substring(0, 10) } return '' }
function Txt($s) { if ($null -eq $s) { return '' } return ([string]$s -replace '\s+', ' ').Trim() }
function Curto([string]$s, [int]$n) { if ($s.Length -le $n) { return $s } return $s.Substring(0, $n).TrimEnd() + '…' }
# Primeira letra maiúscula, resto minúsculo (situações do Senado vêm em CAIXA ALTA)
function Frase([string]$s) {
  $s = Txt $s; if (-not $s) { return '' }
  if ($s -cmatch '[a-z]') { return $s }
  $l = $s.ToLower(); return $l.Substring(0, 1).ToUpper() + $l.Substring(1)
}

function ApiGet([string]$url) {
  for ($tent = 1; $tent -le 4; $tent++) {
    try {
      $wc = New-Object Net.WebClient
      $wc.Encoding = [Text.Encoding]::UTF8
      $wc.Headers['Accept'] = 'application/json'
      $wc.Headers['User-Agent'] = 'MonitorLegislativo/1.0'
      $s = $wc.DownloadString($url); $wc.Dispose()
      if ($PausaMs) { Start-Sleep -Milliseconds $PausaMs }
      if (-not $s) { return $null }
      return (ConvertFrom-Json $s)
    } catch {
      if ($tent -eq 4) { throw "Falha ao consultar $url : $($_.Exception.Message)" }
      Start-Sleep -Seconds (3 * $tent)
    }
  }
}
function Esc([string]$s) { return [uri]::EscapeDataString($s) }

# ---------------------------------------------------------------- configuração e regras
$Cfg = $Json.DeserializeObject([IO.File]::ReadAllText($ArqCfg, $Utf8))
$Regras = @()
foreach ($r in $Cfg['regras']) {
  # regras de relação direta também são procuradas no texto integral dos documentos
  $rt = if ($r['nivel'] -eq 'direta') { [regex]::new((PadraoParaTexto $r['padrao']), 'IgnoreCase') } else { $null }
  $Regras += @{ re = [regex]::new($r['padrao'], 'IgnoreCase'); reTexto = $rt; nivel = $r['nivel']; peso = [int]$r['peso']; motivo = $r['motivo'] }
}
$Md5 = [Security.Cryptography.MD5]::Create()
function ArqTexto($p, $d) {
  $h = -join ($Md5.ComputeHash([Text.Encoding]::UTF8.GetBytes([string]$d['u'])) | ForEach-Object { $_.ToString('x2') })
  $pasta = if ($p['casa'] -eq 'cn') { "sf-$($p['codigo'])" } else { [string]$p['id'] }   # Congresso: pasta da época em que ficava no Senado
  return Join-Path (Join-Path $DirTextos $pasta) "$h.txt"
}
$LimiarMedia = [int]$Cfg['limiar_media']
$Acompanhar = @{}
foreach ($a in $Cfg['acompanhar']) { $Acompanhar["$($a['casa'])|$($a['sigla'])|$($a['numero'])|$($a['ano'])".ToUpper()] = $a }

function Classificar($p) {
  $texto = Normalizar ("$($p['ementa']) | $($p['indexacao'])")
  $score = 0; $direta = $false; $motivos = @()
  foreach ($r in $Regras) {
    $m = $r.re.Match($texto)
    if ($m.Success) {
      $score += $r.peso; if ($r.nivel -eq 'direta') { $direta = $true }
      $motivos += @{ motivo = $r.motivo; termo = $m.Value.Trim(); nivel = $r.nivel; fonte = 'ementa' }
    }
  }
  # relação de cada documento com a PGM: título/descrição (sem a ementa, que o Senado repete nas descrições)
  # e texto integral (regras de relação direta)
  $en = Normalizar $p['ementa']
  $textoDireto = @{}   # motivo -> primeira ocorrência no texto de algum documento
  foreach ($d in @($p['docs'])) {
    $tn = Normalizar $d['t']; if ($en.Length -gt 30) { $tn = $tn.Replace($en, ' ').Replace($en.TrimEnd('.'), ' ') }
    $ms = @()
    foreach ($r in $Regras) { $m = $r.re.Match($tn); if ($m.Success) { $ms += @{ motivo = $r.motivo; termo = $m.Value.Trim(); fonte = 'titulo'; nivel = $r.nivel } } }
    $a = ArqTexto $p $d
    if (Test-Path $a) {
      $o = [IO.File]::ReadAllText($a, $Utf8)
      if ($o.Length -lt 40) { $d['txt'] = 'vazio' }
      else {
        $d['txt'] = 'ok'; $nt = NormalizarMesmoTamanho $o
        foreach ($r in $Regras) {
          if (-not $r.reTexto -or @($ms | Where-Object { $_.motivo -eq $r.motivo }).Count) { continue }
          $mt = $r.reTexto.Match($nt)
          if ($mt.Success) {
            $x = @{ motivo = $r.motivo; termo = ($o.Substring($mt.Index, $mt.Length) -replace '\s+', ' ').Trim(); fonte = 'texto'; nivel = $r.nivel; trecho = (Trecho2 $o $mt.Index $mt.Length) }
            $ms += $x
            if (-not $textoDireto.ContainsKey($r.motivo)) { $textoDireto[$r.motivo] = @{ x = $x; d = $d; r = $r } }
          }
        }
      }
    } elseif ($d.ContainsKey('txt')) { [void]$d.Remove('txt') }
    if ($ms.Count) {
      $d['pgm'] = @{ n = $(if (@($ms | Where-Object { $_.nivel -eq 'direta' }).Count) { 'alta' } else { 'media' })
                     m = @($ms | ForEach-Object { $y = @{ motivo = $_.motivo; termo = $_.termo; fonte = $_.fonte }; if ($_.trecho) { $y['trecho'] = $_.trecho }; $y }) }
    } elseif ($d.ContainsKey('pgm')) { [void]$d.Remove('pgm') }
  }
  # regras diretas encontradas só no texto integral também contam para a proposição
  foreach ($k in $textoDireto.Keys) {
    if (@($motivos | Where-Object { $_.motivo -eq $k }).Count) { continue }
    $t = $textoDireto[$k]
    $score += $t.r.peso; $direta = $true
    $motivos += @{ motivo = $k; termo = $t.x.termo; nivel = 'direta'; fonte = 'texto'; doc = "$($t.d['tipo']): $($t.d['t'])"; url = $t.d['u']; trecho = $t.x.trecho }
  }
  $chave = "$($p['casa'])|$($p['tipo'])|$($p['numero'])|$($p['ano'])".ToUpper()
  if ($p['casa'] -eq 'cn' -and -not $Acompanhar.ContainsKey($chave)) { $chave = "SF|$($p['tipo'])|$($p['numero'])|$($p['ano'])".ToUpper() }
  $p['acompanhada'] = $Acompanhar.ContainsKey($chave)
  if ($p['acompanhada']) {
    $nota = $Acompanhar[$chave]['nota']
    $motivos += @{ motivo = 'Incluída na lista de acompanhamento federal (config\federal.json)'; termo = $(if ($nota) { $nota } else { 'lista de acompanhamento' }); nivel = 'indireta'; fonte = 'lista' }
    if ($score -lt $LimiarMedia) { $score = $LimiarMedia }
  }
  $nivel = if ($direta) { 'alta' } elseif ($score -ge $LimiarMedia) { 'media' } elseif ($score -gt 0) { 'baixa' } else { 'nenhuma' }
  $p['relev'] = @{ nivel = $nivel; score = $score; motivos = $motivos }
}
function Interessa($p) { return $p['acompanhada'] -or $p['relev']['nivel'] -eq 'alta' -or $p['relev']['nivel'] -eq 'media' }

# ---------------------------------------------------------------- desfecho
$ReLei = '(LEI COMPLEMENTAR|LEI ORDINARIA|LEI|EMENDA CONSTITUCIONAL|DECRETO LEGISLATIVO|RESOLUCAO)\s*(N\.?\s*|NO\s*|N\s+)?(\d{1,3}(\.\d{3})*|\d+)\s*(/|,\s*DE\s*(\d{1,2}\s*DE\s*\w+\s*DE\s*)?)(\d{4})'
function LeiNoTexto([string]$t) {
  $n = Normalizar $t
  $m = [regex]::Match($n, $ReLei)
  if (-not $m.Success) { return $null }
  $tipo = ((Get-Culture).TextInfo.ToTitleCase($m.Groups[1].Value.ToLower()) -replace 'Lei Ordinaria', 'Lei' -replace 'Resolucao', 'Resolução')
  return "$tipo nº $($m.Groups[3].Value)/$($m.Groups[7].Value)"
}
function DesfechoCD($p, $tramBruta) {
  $s = Normalizar $p['situacao']
  $p['cat'] = 'tramitacao'; $p['aguardando'] = $false; $p['lei'] = $null; $p['desfecho'] = ''
  if ($s -match 'TRANSFORMAD[OA] (EM|NA|NO)|NORMA JURIDICA') {
    $p['cat'] = 'aprovado'; $p['ativo'] = $false
    $lt = $null
    foreach ($t in @($tramBruta | Sort-Object { $_.sequencia } -Descending)) { $lt = LeiNoTexto ("$($t.descricaoTramitacao) $($t.despacho)"); if ($lt -and ("$($t.descricaoTramitacao) $($t.despacho)") -match 'Transforma|Norma|Sancion|Promulga') { break } else { $lt = $null } }
    if ($lt) { $p['lei'] = @{ t = $lt; u = $p['url'] } }
    $p['desfecho'] = if ($lt) { "Aprovado – $lt" } else { "Aprovado – $($p['situacao'])" }
  } elseif ($s -match 'AGUARDANDO (SANCAO|PROMULGACAO)') {
    $p['cat'] = 'aprovado'; $p['aguardando'] = $true; $p['desfecho'] = 'Aprovado – aguardando sanção/promulgação'
  } elseif ($s -match '^(ARQUIVAD|VETAD|RETIRAD|PERDEU|PREJUDICAD|REJEITAD|TRAMITACAO FINALIZADA|DEVOLVID|CANCELAD)') {
    $p['cat'] = 'arquivado'; $p['ativo'] = $false; $p['desfecho'] = $p['situacao']
  }
  if ($p['cat'] -ne 'tramitacao') { $p['dataDesfecho'] = $p['ultTram'] }
}
function DesfechoSF($p, $det) {
  $p['cat'] = 'tramitacao'; $p['aguardando'] = $false; $p['lei'] = $null; $p['desfecho'] = ''
  $ng = $det.normaGerada
  $temNorma = $ng -and @($ng.PSObject.Properties).Count -gt 0
  $s = Normalizar $p['situacao']
  if ($temNorma) {
    $p['cat'] = 'aprovado'; $p['ativo'] = $false
    $props = @{}; foreach ($pr in $ng.PSObject.Properties) { $props[$pr.Name] = $pr.Value }
    $desc = @('descricao', 'identificacao', 'descricaoIdentificacao', 'norma') | Where-Object { $props[$_] } | Select-Object -First 1
    $t = if ($desc) { [string]$props[$desc] } else { (@($props['tipo'], $props['descricaoTipo'], $props['sigla']) | Where-Object { $_ } | Select-Object -First 1) + " nº $($props['numero'])/$($props['ano'])" }
    $lt = LeiNoTexto $t; if ($lt) { $t = $lt }
    $u = @('url', 'urlTexto', 'urlNorma') | Where-Object { $props[$_] } | Select-Object -First 1
    $p['lei'] = @{ t = (Txt $t); u = $(if ($u) { [string]$props[$u] } else { $p['url'] }) }
    $p['desfecho'] = "Aprovado – $(Txt $t)"
  } elseif ($s -match 'AGUARDANDO (SANCAO|PROMULGACAO)|REMETIDA A SANCAO|ENVIADA A SANCAO') {
    $p['cat'] = 'aprovado'; $p['aguardando'] = $true; $p['desfecho'] = 'Aprovado – aguardando sanção/promulgação'
  } elseif (-not $p['ativo']) {
    if ($s -match 'REMETID|ENVIAD') { $p['desfecho'] = '' }  # foi para a outra casa: não é desfecho
    else { $p['cat'] = 'arquivado'; $p['desfecho'] = $p['situacao'] }
  }
  if ($p['cat'] -ne 'tramitacao') { $p['dataDesfecho'] = $p['ultTram'] }
}

# ---------------------------------------------------------------- Câmara dos Deputados
function IdsCD([string]$sigla, $numero, $ano) {
  $r = ApiGet "$ApiCD/proposicoes?siglaTipo=$sigla&numero=$numero&ano=$ano"
  return @($r.dados | ForEach-Object { [string]$_.id })
}
function BuscarCD([string]$termo) {
  $tipos = (@($Cfg['tipos_cd']) | ForEach-Object { "siglaTipo=$_" }) -join '&'
  $ids = @(); $pag = 1
  while ($true) {
    $r = ApiGet "$ApiCD/proposicoes?keywords=$(Esc $termo)&$tipos&dataApresentacaoInicio=$($Cfg['busca_desde'])&itens=100&pagina=$pag&ordem=DESC&ordenarPor=id"
    $l = @($r.dados); $ids += @($l | ForEach-Object { [string]$_.id })
    if ($l.Count -lt 100 -or $pag -ge 20) { break }
    $pag++
  }
  return $ids
}
# Lê só o cadastro (para decidir se interessa); a ficha completa vem em CompletarCD
function LerCD([string]$id) {
  $d = (ApiGet "$ApiCD/proposicoes/$id").dados
  $st = $d.statusProposicao
  $p = @{
    id = "cd-$id"; casa = 'cd'; codigo = $id; tipo = [string]$d.siglaTipo; numero = [string]$d.numero; ano = [string]$d.ano
    materia = "$($d.siglaTipo) $($d.numero)/$($d.ano)"; proc = "$($d.numero)/$($d.ano)"
    ementa = Txt $d.ementa; indexacao = Txt $d.keywords; natureza = Txt $d.descricaoTipo
    situacao = Txt $(if ($st.descricaoSituacao) { $st.descricaoSituacao } else { $st.descricaoTramitacao })
    localizacao = Txt $st.siglaOrgao; ultTram = Dia $st.dataHora; abertura = Dia $d.dataApresentacao
    url = "https://www.camara.leg.br/proposicoesWeb/fichadetramitacao?idProposicao=$id"
    inteiroTeor = [string]$d.urlInteiroTeor; ativo = $true; vot = @(); temas = @(); docs = @(); tram = @(); autores = ''
  }
  Classificar $p
  return $p
}
function CompletarCD($p) {
  $id = $p['codigo']
  $p['autores'] = (@((ApiGet "$ApiCD/proposicoes/$id/autores").dados | ForEach-Object { Txt $_.nome }) -join '; ')
  try { $p['temas'] = @((ApiGet "$ApiCD/proposicoes/$id/temas").dados | ForEach-Object { Txt $_.tema }) } catch { $p['temas'] = @() }
  $tr = @((ApiGet "$ApiCD/proposicoes/$id/tramitacoes").dados)
  $p['tram'] = @($tr | Sort-Object { $_.sequencia } -Descending | ForEach-Object {
      $desc = Txt $_.descricaoTramitacao; $desp = Txt $_.despacho
      @{ data = Dia $_.dataHora; orgao = Txt $_.siglaOrgao; desc = $(if ($desp -and $desp -ne $desc) { "$desc – $desp" } else { $desc }) }
    })
  $docs = @(); $vistos = @{}
  if ($p['inteiroTeor']) { $docs += @{ tipo = 'Proposição'; t = "Inteiro teor – $($p['materia'])"; u = $p['inteiroTeor']; data = $p['abertura'] }; $vistos[$p['inteiroTeor']] = 1 }
  foreach ($t in @($tr | Sort-Object { $_.sequencia })) {
    $u = [string]$t.url
    if (-not $u -or $vistos.ContainsKey($u)) { continue }
    $vistos[$u] = 1
    $docs += @{ tipo = (Txt $t.descricaoTramitacao); t = (Curto (Txt $(if ($t.despacho) { $t.despacho } else { $t.descricaoTramitacao })) 220); u = $u; data = (Dia $t.dataHora) }
  }
  $p['docs'] = @($docs | Sort-Object { $_['data'] } -Descending)
  $p.Remove('inteiroTeor')
  $ultimo = $p['tram'] | Select-Object -First 1
  if ($ultimo -and $ultimo['data'] -gt $p['ultTram']) { $p['ultTram'] = $ultimo['data'] }
  Classificar $p
  DesfechoCD $p $tr
}

# ---------------------------------------------------------------- Senado Federal
$TiposSF = @{}; foreach ($t in @($Cfg['tipos_sf']) + @($Cfg['catalogo_tipos_cn'])) { $TiposSF[$t] = 1 }   # inclui as matérias do Congresso Nacional
function ListaSF([string]$consulta) {
  $r = ApiGet "$ApiSF/processo?$consulta"
  return @($r | Where-Object { $_ -and $_.id })
}
function SiglaDe([string]$identificacao) { if ($identificacao -match '^(\S+)\s+(\d+)(-\S+)?/(\d{4})') { return @($Matches[1], $Matches[2], $Matches[4]) } return @('', '', '') }
# matérias do Congresso Nacional (casa identificadora CN) vêm do Senado, mas formam a casa 'cn'
function CasaSF($item) { if ([string]$item.casaIdentificadora -eq 'CN') { return 'cn' } return 'sf' }
function LerSF($item) {
  $sn = SiglaDe $item.identificacao
  $cod = [string]$item.codigoMateria
  $p = @{
    id = "$(CasaSF $item)-$($item.id)"; casa = (CasaSF $item); codigo = [string]$item.id; codigoMateria = $cod
    tipo = $sn[0]; numero = $sn[1]; ano = $sn[2]; materia = Txt $item.identificacao; proc = "$($sn[1])/$($sn[2])"
    ementa = Txt $item.ementa; indexacao = ''; natureza = Txt $item.tipoDocumento; autores = Txt $item.autoria
    situacao = Frase $item.situacaoAtual; localizacao = ''; ultTram = Dia $item.dataSituacaoAtual; abertura = Dia $item.dataApresentacao
    url = $(if ($cod) { "https://www25.senado.leg.br/web/atividade/materias/-/materia/$cod" } else { "https://www25.senado.leg.br/web/atividade/materias" })
    urlTexto = [string]$item.urlDocumento; ativo = ([string]$item.tramitando -eq 'Sim'); vot = @(); temas = @(); docs = @(); tram = @()
  }
  if ($item.casaIdentificadora -and $item.casaIdentificadora -notin @('SF', 'CN')) { $p['natureza'] = "$($p['natureza']) (origem: $($item.casaIdentificadora))" }
  Classificar $p
  return $p
}
function CompletarSF($p) {
  $det = ApiGet "$ApiSF/processo/$($p['codigo'])"
  if ($det.documento) {
    $p['indexacao'] = Txt (($det.documento.indexacao -replace '\s*,\s*', ', ') -replace '\s+\.$', '')
    if (-not $p['autores'] -and $det.documento.autoria) { $p['autores'] = (@($det.documento.autoria | ForEach-Object { Txt $_.autor }) -join '; ') }
  }
  $p['ativo'] = ([string]$det.tramitando -eq 'Sim')
  if ($det.situacaoAtual) { $p['situacao'] = Frase $det.situacaoAtual }
  $tram = @()
  foreach ($a in @($det.autuacoes)) {
    if (-not $p['localizacao'] -and $a.siglaColegiadoControleAtual) { $p['localizacao'] = Txt $a.siglaColegiadoControleAtual }
    foreach ($i in @($a.informesLegislativos)) { if ($i) { $tram += @{ data = Dia $i.data; orgao = Txt $i.colegiado.sigla; desc = Txt $i.descricao } } }
  }
  $p['tram'] = @($tram | Sort-Object { $_['data'] } -Descending)
  $docs = @(); $vistos = @{}
  if ($p['urlTexto']) { $docs += @{ tipo = 'Proposição'; t = "Texto inicial – $($p['materia'])"; u = $p['urlTexto']; data = $p['abertura'] }; $vistos[$p['urlTexto']] = 1 }
  try {
    foreach ($d in @(ApiGet "$ApiSF/processo/documento?idProcesso=$($p['codigo'])")) {
      if (-not $d -or -not $d.urlDocumento -or $vistos.ContainsKey([string]$d.urlDocumento)) { continue }
      $vistos[[string]$d.urlDocumento] = 1
      $t = Txt $d.identificacao; if ($d.autoria) { $t = "$t ($(Txt $d.autoria))" }
      $docs += @{ tipo = (Txt $d.descricaoTipo); t = (Curto $t 220); u = [string]$d.urlDocumento; data = (Dia $(if ($d.dataRecebimento) { $d.dataRecebimento } else { $d.dataDocumento })) }
    }
  } catch { Log "  aviso: documentos de $($p['materia']) indisponíveis ($($_.Exception.Message))" }
  $p['docs'] = @($docs | Sort-Object { $_['data'] } -Descending)
  $p.Remove('urlTexto')
  $ultimo = $p['tram'] | Select-Object -First 1
  if ($ultimo -and $ultimo['data'] -gt $p['ultTram']) { $p['ultTram'] = $ultimo['data'] }
  Classificar $p
  DesfechoSF $p $det
}

# ---------------------------------------------------------------- comparação com a coleta anterior
$eventos = New-Object System.Collections.ArrayList
function NovoEvento($p, [string]$tipo, [string]$desc, [string]$data, $extra) {
  $e = @{ data = $data; coleta = $Hoje; id = $p['id']; tipo = $tipo; desc = $desc }
  if ($extra) { foreach ($k in $extra.Keys) { $e[$k] = $extra[$k] } }
  [void]$eventos.Add($e)
}
function ChaveTram($t) { return "$($t['data'])|$($t['orgao'])|$($t['desc'])" }
function Comparar($novo, $antigo) {
  $novo['primeiroVisto'] = if ($antigo) { $antigo['primeiroVisto'] } else { $Hoje }
  if (-not $antigo) {
    # Primeira leitura desta proposição: registra como histórico o que ocorreu nos últimos 30 dias.
    foreach ($d in $novo['docs']) { $d['visto'] = '' }
    if ($novo['abertura'] -and $novo['abertura'] -ge $Corte30) {
      NovoEvento $novo 'novo_processo' "Proposição apresentada em $(([datetime]$novo['abertura']).ToString('dd/MM/yyyy'))" $novo['abertura'] @{ inicial = $true }
    }
    foreach ($t in $novo['tram']) {
      if ($t['data'] -and $t['data'] -ge $Corte30) { NovoEvento $novo 'nova_tramitacao' "$($t['orgao']) – $($t['desc'])" $t['data'] @{ inicial = $true } }
    }
    return
  }
  $vistos = @{}; foreach ($d in $antigo['docs']) { $vistos[$d['u']] = $d['visto'] }
  foreach ($d in $novo['docs']) {
    if ($vistos.ContainsKey($d['u'])) { $d['visto'] = $vistos[$d['u']] }
    else { $d['visto'] = $Hoje; NovoEvento $novo 'novo_documento' "$($d['tipo']): $($d['t'])" $Hoje @{ url = $d['u']; tipoDoc = $d['tipo'] } }
  }
  $chaves = @{}; foreach ($t in $antigo['tram']) { $chaves[(ChaveTram $t)] = 1 }
  foreach ($t in $novo['tram']) {
    if (-not $chaves.ContainsKey((ChaveTram $t))) { NovoEvento $novo 'nova_tramitacao' "$($t['orgao']) – $($t['desc'])" $(if ($t['data']) { $t['data'] } else { $Hoje }) $null }
  }
  if ($antigo['situacao'] -ne $novo['situacao']) { NovoEvento $novo 'mudanca_situacao' "Situação: $($antigo['situacao']) → $($novo['situacao'])" $Hoje $null }
  if ($antigo['ativo'] -and -not $novo['ativo']) { NovoEvento $novo 'saiu_tramitacao' "Encerrada a tramitação: $($novo['situacao'])" $Hoje $null }
}

# ---------------------------------------------------------------- texto integral dos documentos
$script:ResTextos = @{ tentados = 0; ok = 0; vazios = 0; falhas = 0 }
function ComTexto($p) { return $p['ativo'] -or $p['acompanhada'] -or $p['aguardando'] }
function ObterTextos([array]$listaProcs) {
  $pend = New-Object Collections.ArrayList
  foreach ($p in $listaProcs) {
    if (-not (ComTexto $p)) { continue }
    foreach ($d in $p['docs']) { if ($d['u'] -and -not (Test-Path (ArqTexto $p $d))) { [void]$pend.Add(@($p, $d)) } }
  }
  if ($pend.Count -eq 0) { Log 'Textos federais: nenhum documento novo.'; return }
  Log "Textos federais a extrair: $($pend.Count) documentos."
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
    $arq = ArqTexto $par[0] $par[1]
    $ps = [PowerShell]::Create(); $ps.RunspacePool = $pool
    [void]$ps.AddScript($tarefa).AddArgument([string]$par[1]['u']).AddArgument($arq).AddArgument($lib).AddArgument($PausaMs * $threads)
    [void]$jobs.Add(@{ ps = $ps; h = $ps.BeginInvoke(); arq = $arq; url = [string]$par[1]['u'] })
  }
  $n = 0; $ok = 0; $vazios = 0; $falhas = 0; $t0 = Get-Date
  foreach ($j in $jobs) {
    if (-not $j.h.AsyncWaitHandle.WaitOne(600000)) {
      $j.ps.Stop(); $j.ps.Dispose(); $n++; $falhas++
      $dir = Split-Path $j.arq -Parent; if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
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
  Log "Textos federais: $ok extraídos, $vazios sem texto (digitalizados/vazios), $falhas falhas (serão tentados de novo) – $threads threads."
  $script:ResTextos = @{ tentados = $pend.Count; ok = $ok; vazios = $vazios; falhas = $falhas }
}

# ---------------------------------------------------------------- execução
$inicio = Get-Date
$estado = $null
if (Test-Path $ArqEstado) { $estado = $Json.DeserializeObject([IO.File]::ReadAllText($ArqEstado, $Utf8)) }
$antigos = @{}
if ($estado) {
  $migrar = @{}
  foreach ($p in $estado['processos']) {
    # matérias do Congresso Nacional que antes ficavam na aba do Senado passam para a casa 'cn'
    if ($p['casa'] -eq 'sf' -and [string]$p['natureza'] -match '\(origem: CN\)$') {
      $novoId = "cn-$($p['codigo'])"; $migrar[$p['id']] = $novoId
      $p['id'] = $novoId; $p['casa'] = 'cn'; $p['natureza'] = ([string]$p['natureza'] -replace '\s*\(origem: CN\)$', '')
    }
    $antigos[$p['id']] = $p
  }
  foreach ($e in $estado['eventos']) { if ($migrar.ContainsKey($e['id'])) { $e['id'] = $migrar[$e['id']] }; [void]$eventos.Add($e) }
}
$procs = @{}
$falhas = 0

if ($SoReclassificar) {
  if (-not $estado) { Log 'Sem dados federais coletados ainda; nada a reclassificar.'; exit 0 }
  foreach ($p in $antigos.Values) { Classificar $p; $procs[$p['id']] = $p }
} else {
  Log "=== Coleta federal ($Agora) ==="
  # proposições que o catálogo completo (coletor-catalogo.ps1) identificou como de interesse da PGM
  $PgmCat = @{ cd = @(); sf = @(); cn = @() }; $arqPgm = Join-Path $DirDados 'catalogo\pgm.json'
  if (Test-Path $arqPgm) { $PgmCat = $Json.DeserializeObject([IO.File]::ReadAllText($arqPgm, $Utf8)) }
  # 1) Câmara dos Deputados
  $idsCD = [ordered]@{}
  foreach ($a in @($Cfg['acompanhar'] | Where-Object { $_['casa'] -eq 'cd' })) {
    try { foreach ($i in (IdsCD $a['sigla'] $a['numero'] $a['ano'])) { $idsCD[$i] = 'lista' } }
    catch { $falhas++; Log "  falha ao localizar $($a['sigla']) $($a['numero'])/$($a['ano']) na Câmara: $($_.Exception.Message)" }
  }
  $achadosCD = 0
  foreach ($k in $Cfg['buscas_cd']) {
    try { $r = BuscarCD $k; $achadosCD += $r.Count; foreach ($i in $r) { if (-not $idsCD.Contains($i)) { $idsCD[$i] = 'busca' } }; Log "  Câmara – busca '$k': $($r.Count) proposições" }
    catch { $falhas++; Log "  falha na busca '$k' da Câmara: $($_.Exception.Message)" }
  }
  foreach ($i in @($PgmCat['cd'])) { if ($i -and -not $idsCD.Contains([string]$i)) { $idsCD[[string]$i] = 'catalogo' } }
  foreach ($p in $antigos.Values) { if ($p['casa'] -eq 'cd' -and $p['ativo'] -and -not $idsCD.Contains($p['codigo'])) { $idsCD[$p['codigo']] = 'estado' } }
  Log "Câmara dos Deputados: $($idsCD.Count) proposições a verificar"
  $n = 0
  foreach ($id in @($idsCD.Keys)) {
    $n++; if ($n % 50 -eq 0) { Log "  ... $n de $($idsCD.Count)" }
    $chave = "cd-$id"
    try {
      $p = LerCD $id
      $conhecido = $antigos.ContainsKey($chave)
      if (-not (Interessa $p) -and -not $conhecido) { continue }
      if ($antigos.ContainsKey($chave) -and -not $antigos[$chave]['ativo'] -and $antigos[$chave]['situacao'] -eq $p['situacao'] -and $antigos[$chave]['ultTram'] -eq $p['ultTram']) { $procs[$chave] = $antigos[$chave]; continue }
      CompletarCD $p
      if (-not $conhecido -and -not $p['acompanhada'] -and -not $p['ativo']) { continue }  # encontrada pela busca, mas já encerrada
      Comparar $p $antigos[$chave]
      $procs[$chave] = $p
    } catch { $falhas++; Log "  falha em cd-$id : $($_.Exception.Message)"; if ($antigos.ContainsKey($chave)) { $procs[$chave] = $antigos[$chave] } }
  }
  # 2) Senado Federal
  $itensSF = [ordered]@{}
  foreach ($a in @($Cfg['acompanhar'] | Where-Object { $_['casa'] -in @('sf', 'cn') })) {
    try { foreach ($it in (ListaSF "sigla=$($a['sigla'])&numero=$($a['numero'])&ano=$($a['ano'])")) { $itensSF[[string]$it.id] = $it } }
    catch { $falhas++; Log "  falha ao localizar $($a['sigla']) $($a['numero'])/$($a['ano']) no Senado: $($_.Exception.Message)" }
  }
  foreach ($k in $Cfg['buscas_sf']) {
    try {
      $r = @(ListaSF "tramitando=S&termo=$(Esc $k)" | Where-Object { $TiposSF.ContainsKey((SiglaDe $_.identificacao)[0]) })
      foreach ($it in $r) { if (-not $itensSF.Contains([string]$it.id)) { $itensSF[[string]$it.id] = $it } }
      Log "  Senado – busca '$k': $($r.Count) proposições"
    } catch { $falhas++; Log "  falha na busca '$k' do Senado: $($_.Exception.Message)" }
  }
  foreach ($i in @($PgmCat['sf']) + @($PgmCat['cn'])) {
    if (-not $i -or $itensSF.Contains([string]$i) -or $antigos.ContainsKey("sf-$i") -or $antigos.ContainsKey("cn-$i")) { continue }
    try { foreach ($it in (ListaSF "idProcesso=$i")) { $itensSF[[string]$it.id] = $it } } catch { $falhas++; Log "  falha ao localizar sf-$i : $($_.Exception.Message)" }
  }
  foreach ($p in $antigos.Values) {
    if ($p['casa'] -in @('sf', 'cn') -and $p['ativo'] -and -not $itensSF.Contains($p['codigo'])) {
      try { foreach ($it in (ListaSF "idProcesso=$($p['codigo'])")) { $itensSF[[string]$it.id] = $it } } catch { $falhas++; $procs[$p['id']] = $p }
    }
  }
  Log "Senado Federal e Congresso Nacional: $($itensSF.Count) proposições a verificar"
  foreach ($id in @($itensSF.Keys)) {
    $chave = "$(CasaSF $itensSF[$id])-$id"
    try {
      $p = LerSF $itensSF[$id]
      $conhecido = $antigos.ContainsKey($chave)
      CompletarSF $p   # a indexação (palavras-chave) só vem na ficha completa
      if (-not (Interessa $p) -and -not $conhecido) { continue }
      if (-not $conhecido -and -not $p['acompanhada'] -and -not $p['ativo']) { continue }
      Comparar $p $antigos[$chave]
      $procs[$chave] = $p
    } catch { $falhas++; Log "  falha em $chave : $($_.Exception.Message)"; if ($antigos.ContainsKey($chave)) { $procs[$chave] = $antigos[$chave] } }
  }
  # proposições já encerradas continuam no histórico
  foreach ($p in $antigos.Values) { if (-not $procs.ContainsKey($p['id']) -and -not $p['ativo']) { $procs[$p['id']] = $p } }
  if ($procs.Count -eq 0 -or ($antigos.Count -gt 0 -and $procs.Count -lt $antigos.Count * 0.5)) {
    Log "ERRO: foram lidas só $($procs.Count) proposições (antes: $($antigos.Count)). Os dados anteriores foram mantidos."
    exit 2
  }
  $porCasa = @{}; foreach ($c in 'cd', 'sf', 'cn') { $porCasa[$c] = @($procs.Values | Where-Object { $_['casa'] -eq $c }).Count }
  Log ("Coleta federal: {0} proposições ({1} na Câmara, {2} no Senado, {3} no Congresso), {4} falhas" -f $procs.Count, $porCasa.cd, $porCasa.sf, $porCasa.cn, $falhas)
  if (-not $SemTextos) {
    ObterTextos @($procs.Values)
    foreach ($p in $procs.Values) { Classificar $p }   # reaplica as regras com os textos novos
  }
}

# ---------------------------------------------------------------- saída
$corteEv = $AgoraDt.AddDays(-365).ToString('yyyy-MM-dd')
$eventosFinais = @($eventos | Where-Object { $_['data'] -ge $corteEv -and $procs.ContainsKey($_['id']) } | Sort-Object { $_['data'] } -Descending)
$execucoes = @(); if ($estado -and $estado['execucoes']) { $execucoes = @($estado['execucoes']) }
if (-not $SoReclassificar) {
  $execucoes = @(@{ inicio = $inicio.ToString('yyyy-MM-dd HH:mm'); fim = (Get-Date).ToString('yyyy-MM-dd HH:mm'); tipo = 'federal'; processos = $procs.Count; falhasLeitura = $falhas
                    textosExtraidos = $script:ResTextos.ok; falhasTextos = $script:ResTextos.falhas; semTextos = [bool]$SemTextos
                    novidades = @($eventosFinais | Where-Object { $_['coleta'] -eq $Hoje -and -not $_['inicial'] }).Count }) + $execucoes | Select-Object -First 20
}
$saida = [ordered]@{
  versao = 1
  ultimaColeta = if ($SoReclassificar -and $estado) { $estado['ultimaColeta'] } else { $Agora }
  reclassificadoEm = $Agora
  inicioMonitoramento = if ($estado -and $estado['inicioMonitoramento']) { $estado['inicioMonitoramento'] } else { $Hoje }
  status = $(
    $txOk = 0; $txVazio = 0; $txPend = 0
    foreach ($p in $procs.Values) { if (-not (ComTexto $p)) { continue }; foreach ($d in $p['docs']) { if ($d['txt'] -eq 'ok') { $txOk++ } elseif ($d['txt'] -eq 'vazio') { $txVazio++ } else { $txPend++ } } }
    @{ horario = '09:00'; textosOk = $txOk; textosVazios = $txVazio; textosPendentes = $txPend })
  execucoes = @($execucoes)
  processos = @($procs.Values | Sort-Object { $_['ultTram'] } -Descending)
  eventos = $eventosFinais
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
$jsonTxt = $Json.Serialize((Plano $saida).psobject.BaseObject)
if (-not $SoReclassificar) { [IO.File]::WriteAllText($ArqEstado, $jsonTxt, $Utf8) }
[IO.File]::WriteAllText($ArqJs, "window.DADOS_FEDERAL = $jsonTxt;", $Utf8)
# índice do texto integral para a busca no painel (minúsculas, sem acentos), carregado sob demanda
$idx = New-Object 'System.Collections.Generic.Dictionary[string,object]'
foreach ($p in $procs.Values) {
  if (-not (ComTexto $p)) { continue }
  $partes = New-Object Collections.Generic.List[string]
  foreach ($d in $p['docs']) {
    $a = ArqTexto $p $d
    if (Test-Path $a) { $o = [IO.File]::ReadAllText($a, $Utf8); if ($o.Length) { $partes.Add(((NormalizarMesmoTamanho $o).ToLowerInvariant() -replace '\s+', ' ')) } }
  }
  if ($partes.Count) { $idx[[string]$p['id']] = ($partes -join ' | ') }
}
[IO.File]::WriteAllText($ArqJsTxt, "window.TEXTOS = $($Json.Serialize($idx));", $Utf8)
Log ("Painel federal gerado: {0} proposições, {1} eventos, {2} com texto integral." -f $saida.processos.Count, $eventosFinais.Count, $idx.Count)
exit 0
