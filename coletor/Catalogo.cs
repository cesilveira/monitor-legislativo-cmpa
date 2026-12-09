using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

// Download e leitura dos dados abertos (arquivos anuais da Camara dos Deputados e lista do Senado).
// Sem acentos de proposito: o arquivo e compilado pelo PowerShell com Add-Type.
public static class Catalogo {
  static readonly char[] Bordas = new char[] { (char)65279, ' ', '\r', '\n', '\t' };

  // Baixa com compactacao e confere se o JSON chegou inteiro (o servidor as vezes corta a resposta sem acusar erro).
  public static string Baixar(string url, int tentativas) {
    Exception ult = null;
    for (int t = 1; t <= tentativas; t++) {
      try {
        var r = (HttpWebRequest)WebRequest.Create(url);
        r.UserAgent = "MonitorLegislativo/1.0"; r.Accept = "application/json";
        r.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
        r.Timeout = 180000; r.ReadWriteTimeout = 180000;
        using (var resp = r.GetResponse())
        using (var sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8)) {
          string s = sr.ReadToEnd().Trim(Bordas);
          if (s.Length > 1 && ((s[0] == '{' && s[s.Length - 1] == '}' && s.Substring(0, s.Length - 1).TrimEnd(Bordas).EndsWith("]")) || (s[0] == '[' && s[s.Length - 1] == ']'))) return s;
          ult = new Exception("arquivo incompleto (" + s.Length + " caracteres)");
        }
      } catch (Exception e) { ult = e; }
      if (t < tentativas) Thread.Sleep(4000 * t);
    }
    throw new Exception("falha ao baixar " + url + ": " + ult.Message);
  }

  // Le a lista "dados" (ou a lista raiz); com campo informado, devolve so os registros cujo campo esta entre os aceitos.
  public static List<Dictionary<string, object>> Ler(string json, string campo, HashSet<string> aceitos) {
    var js = new JavaScriptSerializer(); js.MaxJsonLength = int.MaxValue; js.RecursionLimit = 50;
    object raiz = js.DeserializeObject(json);
    var d = raiz as Dictionary<string, object>;
    var lista = (object[])(d != null ? d["dados"] : raiz);
    var saida = new List<Dictionary<string, object>>();
    foreach (object o in lista) {
      var x = o as Dictionary<string, object>; if (x == null) continue;
      if (!string.IsNullOrEmpty(campo)) {
        object v; if (!x.TryGetValue(campo, out v) || v == null) continue;
        string c = Convert.ToString(v); int b = c.LastIndexOf('/'); if (b >= 0) c = c.Substring(b + 1); // uri -> id
        if (!aceitos.Contains(c)) continue;
      }
      saida.Add(x);
    }
    return saida;
  }

  // ---- linhas do catalogo: um vetor JSON de textos por linha (arquivos pequenos e diferencas minimas no git)
  public static List<string[]> LerLinhas(string arquivo) {
    var js = new JavaScriptSerializer(); js.MaxJsonLength = int.MaxValue;
    var l = new List<string[]>();
    if (!File.Exists(arquivo)) return l;
    foreach (string s in File.ReadAllLines(arquivo, Encoding.UTF8)) if (s.Length > 1) l.Add(js.Deserialize<string[]>(s));
    return l;
  }
  public static void GravarLinhas(string arquivo, IEnumerable<string[]> linhas) {
    var sb = new StringBuilder();
    foreach (string[] x in linhas) { Vetor(sb, x); sb.Append('\n'); }
    File.WriteAllText(arquivo, sb.ToString(), new UTF8Encoding(false));
  }
  public static void Vetor(StringBuilder sb, string[] x) {
    sb.Append('[');
    for (int i = 0; i < x.Length; i++) { if (i > 0) sb.Append(','); Texto(sb, x[i]); }
    sb.Append(']');
  }
  public static void Texto(StringBuilder sb, string s) {
    sb.Append('"');
    foreach (char c in s ?? "") {
      if (c == '"' || c == '\\') sb.Append('\\').Append(c);
      else if (c < ' ' || c == (char)0x2028 || c == (char)0x2029) sb.Append("\\u").Append(((int)c).ToString("x4"));
      else sb.Append(c);
    }
    sb.Append('"');
  }
  // Tira espacos repetidos e quebras de linha; corta em max caracteres (0 = sem limite).
  public static string Limpo(string s, int max) {
    if (string.IsNullOrEmpty(s)) return "";
    var sb = new StringBuilder(s.Length); bool esp = true;
    foreach (char c in s) {
      if (char.IsWhiteSpace(c) || char.IsControl(c)) { if (!esp) { sb.Append(' '); esp = true; } }
      else { sb.Append(c); esp = false; }
    }
    string r = sb.ToString().TrimEnd();
    if (max > 0 && r.Length > max) r = r.Substring(0, max).TrimEnd() + (char)0x2026;
    return r;
  }
}