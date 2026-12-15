# Cria (ou atualiza) a tarefa agendada do Windows que roda a coleta nos dias úteis (segunda a sexta).
# Uso: clique com o botão direito > "Executar com o PowerShell"  (ou: powershell -ExecutionPolicy Bypass -File instalar-agendamento.ps1 -Hora 09:00)
#
# A tarefa dispara no horário, depois a cada 30 minutos até as 18h, ao entrar no Windows e ao desbloquear a tela.
# O próprio coletar-e-publicar.ps1 (opção -Agendada) ignora os disparos em fim de semana, antes do horário
# e depois que a atualização do dia já foi concluída. Assim, um notebook em repouso às 09:00 atualiza
# assim que voltar a ser usado, sem depender de o Windows recuperar o horário perdido.
param([string]$Hora = '09:00', [switch]$Remover)

$nome = 'Monitor Legislativo CMPA'
if ($Remover) {
  Unregister-ScheduledTask -TaskName $nome -Confirm:$false -ErrorAction SilentlyContinue
  Write-Host "Tarefa '$nome' removida."
  return
}
$script = Join-Path $PSScriptRoot 'coletar-e-publicar.ps1'
$acao = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`" -Agendada -HoraInicio $Hora" -WorkingDirectory $PSScriptRoot

$diario = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday, Tuesday, Wednesday, Thursday, Friday -At $Hora
$diario.Repetition = (New-ScheduledTaskTrigger -Once -At $Hora -RepetitionInterval (New-TimeSpan -Minutes 30) -RepetitionDuration (New-TimeSpan -Hours 9)).Repetition
$usuario = "$env:USERDOMAIN\$env:USERNAME"
$logon = New-ScheduledTaskTrigger -AtLogOn -User $usuario
$classe = Get-CimClass -Namespace Root/Microsoft/Windows/TaskScheduler -ClassName MSFT_TaskSessionStateChangeTrigger
$desbloqueio = New-CimInstance -CimClass $classe -ClientOnly -Property @{ StateChange = [uint32]8; UserId = $usuario; Enabled = $true }   # 8 = desbloqueio da sessão

# StartWhenAvailable: se o computador estiver desligado no horário, roda assim que for ligado.
# WakeToRun: tenta acordar o computador do repouso no horário (nem todo notebook permite).
# Sem exigir rede no disparo: o script espera a internet por até 1 hora.
$config = New-ScheduledTaskSettingsSet -StartWhenAvailable -WakeToRun -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 4)
Register-ScheduledTask -TaskName $nome -Action $acao -Trigger @($diario, $logon, $desbloqueio) -Settings $config -Description 'Coleta (dias úteis) dos processos da Câmara Municipal de Porto Alegre, da Câmara dos Deputados, do Senado e do Congresso Nacional e envio ao painel online (Monitor Legislativo).' -Force | Out-Null
$t = Get-ScheduledTask -TaskName $nome
Write-Host "Tarefa '$nome' agendada para segunda a sexta a partir das $Hora (com novas tentativas a cada 30 minutos, ao entrar no Windows e ao desbloquear a tela). Estado: $($t.State)"
