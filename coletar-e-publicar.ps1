# Coleta os dados da Câmara neste computador e envia o resultado ao GitHub,
# que republica o painel online (https://cesilveira.github.io/monitor-legislativo-cmpa/).
# O site da Câmara não aceita conexões dos servidores do GitHub, por isso a coleta é feita aqui.
# Uso: powershell -ExecutionPolicy Bypass -File coletar-e-publicar.ps1
#
# Sem opções, roda em duas etapas, publicando ao fim de cada uma:
#   1) leitura dos processos da Câmara Municipal (~20 min) e das proposições federais
#      (catálogo completo da Câmara dos Deputados e do Senado + leitura detalhada, ~10 min)  -> painel atualizado
#   2) extração dos textos integrais pendentes (pode demorar) -> painel atualizado de novo
#
# -Agendada: usada pela tarefa do Windows, que dispara às 09:00 e também a cada 30 minutos, ao entrar no
# Windows e ao desbloquear a tela. Só roda em dia útil, a partir de -HoraInicio (09:00), se a atualização do dia ainda
# não foi concluída (no máximo 4 tentativas por dia).
param([switch]$SemEnviar, [switch]$SemTextos, [switch]$SoTextos, [switch]$Agendada, [string]$HoraInicio = '09:00')

$ErrorActionPreference = 'Continue'
Set-Location $PSScriptRoot
$dirLog = Join-Path $PSScriptRoot 'dados\logs'
if (-not (Test-Path $dirLog)) { New-Item -ItemType Directory -Path $dirLog -Force | Out-Null }
$log = Join-Path $dirLog ("publicacao-{0:yyyy-MM-dd}.log" -f (Get-Date))
function Registrar([string]$m) { $l = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $m; Write-Host $l; Add-Content -Path $log -Value $l -Encoding UTF8 }
$marcaConcluida = Join-Path $dirLog ("concluida-{0:yyyy-MM-dd}.txt" -f (Get-Date))

if ($Agendada) {
  $agora = Get-Date
  if ($agora.DayOfWeek -in 'Saturday', 'Sunday') { exit 0 }
  if ($agora.TimeOfDay -lt [TimeSpan]$HoraInicio) { exit 0 }
  if (Test-Path $marcaConcluida) { exit 0 }
  $tentativas = if (Test-Path $log) { @(Select-String -Path $log -SimpleMatch '=== Início da atualização' -ErrorAction SilentlyContinue).Count } else { 0 }
  if ($tentativas -ge 4) { exit 0 }
}
Registrar ('=== Início da atualização' + $(if ($Agendada) { ' (agendada)' } else { '' }) + ' ===')

# impede o Windows de entrar em repouso enquanto a atualização roda (vale só para este processo)
try {
  Add-Type -Namespace Win32 -Name Energia -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);' -ErrorAction Stop
  # ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED: mantém também a tela acesa, porque neste notebook
  # (repouso moderno) a tela apagar por inatividade já põe o computador em repouso e corta a internet.
  [void][Win32.Energia]::SetThreadExecutionState([uint32]'0x80000003')
} catch { }

$git = Get-Command git -ErrorAction SilentlyContinue
if (-not $git) { Registrar 'git não encontrado: a coleta será feita, mas não enviada ao GitHub.'; $SemEnviar = $true }

function Enviar([string]$rotulo) {
  if ($SemEnviar) { Registrar "$rotulo concluída (sem envio ao GitHub)."; return $true }
  git add dados 2>&1 | Out-Null
  git diff --cached --quiet
  if ($LASTEXITCODE -eq 0) { Registrar "$rotulo – sem alterações a enviar."; return $true }
  $data = '{0:dd/MM/yyyy}' -f (Get-Date)
  git commit -q -m "$rotulo de $data" 2>&1 | Out-Null
  for ($tent = 1; $tent -le 3; $tent++) {
    $o = git push -q 2>&1
    if ($LASTEXITCODE -eq 0) { Registrar "$rotulo enviada ao GitHub; o painel online será republicado em alguns minutos."; return $true }
    Registrar "Falha ao enviar (tentativa $tent): $o"
    git pull --rebase -q 2>&1 | Out-Null
    Start-Sleep -Seconds 20
  }
  Registrar 'Não foi possível enviar ao GitHub. Os dados ficaram salvos localmente e serão enviados na próxima execução.'
  return $false
}

# Publica no GitHub o andamento (estado/atualizacao.json), que o painel online consulta para avisar
# "Atualizando agora". Esse arquivo fica fora de dados/, por isso não republica o painel.
$inicioAtualizacao = Get-Date
function Situacao([string]$situacao, [string]$etapa) {
  $arq = Join-Path $PSScriptRoot 'estado\atualizacao.json'
  New-Item -ItemType Directory -Path (Split-Path $arq) -Force | Out-Null
  $o = [ordered]@{ situacao = $situacao; etapa = $etapa; inicio = $inicioAtualizacao.ToString('yyyy-MM-ddTHH:mm:sszzz'); registrado = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz') }
  [IO.File]::WriteAllText($arq, ($o | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
  if ($SemEnviar) { return }
  git add -- estado/atualizacao.json 2>&1 | Out-Null
  git commit -q -m "Andamento da atualização: $situacao" -- estado/atualizacao.json 2>&1 | Out-Null
  for ($tent = 1; $tent -le 2; $tent++) {
    git push -q 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { return }
    git pull --rebase --autostash -q 2>&1 | Out-Null
  }
}
function Sair([int]$codigo, [string]$motivo) {
  if ($codigo -eq 0) { Situacao 'concluida' ''; if (-not $SoTextos) { Set-Content -Path $marcaConcluida -Value (Get-Date) -Encoding UTF8 } }
  else { Situacao 'falhou' $motivo }
  Registrar "=== Fim da atualização (código $codigo) ==="
  exit $codigo
}

function Executar([string[]]$opcoes, [string]$script = 'coletor.ps1') {
  # a saída do coletor vai para a tela/registro (Out-Host), para não se misturar ao código de retorno
  $ultimas = New-Object System.Collections.Generic.Queue[string]
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "coletor\$script") @opcoes 2>&1 | ForEach-Object {
    $l = [string]$_; Write-Host $l; $ultimas.Enqueue($l); if ($ultimas.Count -gt 12) { [void]$ultimas.Dequeue() } }
  $codigo = [int]$LASTEXITCODE
  # registra o motivo da falha (últimas linhas exibidas pelo coletor)
  if ($codigo -ne 0) { @($ultimas | Where-Object { $_.Trim() -and $_ -notmatch '^\s*(\+|~|No linha|At line)' } | Select-Object -Last 3) | ForEach-Object { Registrar "   ${script}: $($_.Trim())" } }
  return $codigo
}

# O notebook pode ter acabado de sair do repouso, sem internet ainda: espera a conexão voltar.
function EsperarInternet([int]$minutos = 60, [string[]]$servidores = @('www.camarapoa.rs.gov.br', 'github.com'), [int]$pausa = 15) {
  $limite = (Get-Date).AddMinutes($minutos); $avisou = $false
  while ($true) {
    $fora = @($servidores | Where-Object {
      $c = New-Object Net.Sockets.TcpClient
      try { -not ($c.ConnectAsync($_, 443).Wait(10000) -and $c.Connected) } catch { $true } finally { $c.Close() }
    })
    if ($fora.Count -eq 0) { if ($avisou) { Registrar 'Conexão restabelecida.' }; return $true }
    if ((Get-Date) -ge $limite) { Registrar "Sem conexão com $($fora -join ', ') após $minutos minutos de espera."; return $false }
    if (-not $avisou) { Registrar "Sem conexão com $($fora -join ', '); aguardando por até $minutos minutos..."; $avisou = $true }
    Start-Sleep -Seconds $pausa
  }
}

# Executa um coletor e, se falhar, espera a conexão e tenta de novo (até 3 vezes).
function ExecutarComRepeticao([string[]]$opcoes, [string]$script = 'coletor.ps1', [int]$pausa = 180) {
  for ($tent = 1; $tent -le 3; $tent++) {
    $codigo = Executar $opcoes $script
    if ($codigo -eq 0 -or $tent -eq 3) { return $codigo }
    Registrar "$script terminou com erro (código $codigo) na tentativa $tent de 3; nova tentativa em instantes."
    Start-Sleep -Seconds $pausa
    [void](EsperarInternet 30)
  }
}

if (-not (EsperarInternet)) { Registrar 'Atualização adiada: sem internet. Uma nova tentativa será feita mais tarde.'; Registrar '=== Fim da atualização (sem internet) ==='; exit 1 }
if (-not $SemEnviar) {
  Registrar 'Atualizando cópia local (git pull)...'
  $o = git pull --rebase --autostash -q 2>&1; if ($LASTEXITCODE -ne 0) { Registrar "Aviso no git pull: $o" }
}

$ok = $true
if (-not $SoTextos) {
  Registrar 'Etapa 1: lendo os processos no site da Câmara...'
  Situacao 'em andamento' 'Câmara Municipal de Porto Alegre'
  $codigo = ExecutarComRepeticao @('-SemTextos')
  if ($codigo -ne 0) { Registrar "A coleta terminou com erro (código $codigo). Nada foi enviado."; Sair $codigo 'Falha na leitura dos processos da Câmara Municipal' }
  # proposições federais (APIs da Câmara dos Deputados e do Senado); uma falha aqui não impede a publicação municipal
  Registrar 'Etapa 1b: lendo as proposições da Câmara dos Deputados e do Senado...'
  Situacao 'em andamento' 'Câmara dos Deputados, Senado e Congresso Nacional'
  $codigoCat = ExecutarComRepeticao @() 'coletor-catalogo.ps1'
  if ($codigoCat -ne 0) { Registrar "O catálogo federal completo terminou com erro (código $codigoCat); os dados anteriores foram mantidos." }
  $codigoFed = ExecutarComRepeticao @() 'coletor-federal.ps1'
  if ($codigoFed -ne 0) { Registrar "A coleta federal terminou com erro (código $codigoFed); os dados federais anteriores foram mantidos." }
  $ok = (Enviar 'Coleta') -and $ok
}
if (-not $SemTextos) {
  Registrar 'Etapa 2: extraindo os textos integrais pendentes...'
  Situacao 'em andamento' 'textos integrais (os dados de hoje já foram publicados)'
  $codigo = ExecutarComRepeticao @('-SoTextos')
  if ($codigo -ne 0) { Registrar "A extração de textos terminou com erro (código $codigo)." ; Sair $codigo 'Falha na extração dos textos integrais' }
  $ok = (Enviar 'Extração de textos') -and $ok
}
if ($ok) { Sair 0 '' } else { Sair 1 'Falha ao enviar os dados ao GitHub' }
