# Utilidades de texto integral compartilhadas (normalização rápida, trechos, padrões para texto).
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
