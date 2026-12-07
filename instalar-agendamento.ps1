# Cria (ou atualiza) a tarefa agendada do Windows que roda a coleta nos dias úteis (segunda a sexta).
# Uso: clique com o botão direito > "Executar com o PowerShell"  (ou: powershell -ExecutionPolicy Bypass -File instalar-agendamento.ps1 -Hora 09:00)
param([string]$Hora = '09:00', [switch]$Remover)

$nome = 'Monitor Legislativo CMPA'
if ($Remover) {
  Unregister-ScheduledTask -TaskName $nome -Confirm:$false -ErrorAction SilentlyContinue
  Write-Host "Tarefa '$nome' removida."
  return
}
$script = Join-Path $PSScriptRoot 'coletar-e-publicar.ps1'
$acao = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`"" -WorkingDirectory $PSScriptRoot
$gatilho = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday, Tuesday, Wednesday, Thursday, Friday -At $Hora
# StartWhenAvailable: se o computador estiver desligado no horário, roda assim que for ligado.
$config = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RunOnlyIfNetworkAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 4)
Register-ScheduledTask -TaskName $nome -Action $acao -Trigger $gatilho -Settings $config -Description 'Coleta (dias úteis) dos processos da Câmara Municipal de Porto Alegre, da Câmara dos Deputados e do Senado e envio ao painel online (Monitor Legislativo).' -Force | Out-Null
$t = Get-ScheduledTask -TaskName $nome
Write-Host "Tarefa '$nome' agendada para segunda a sexta às $Hora. Estado: $($t.State)"
