/**
 * Registro de acessos ao Monitor Legislativo (Google Apps Script).
 *
 * Vai colado no editor de scripts de uma planilha do Google (Extensões > Apps Script)
 * e publicado como "App da Web". O painel envia um registro anônimo a cada acesso
 * (código aleatório do navegador, sistema, navegador, aba aberta), e este script grava
 * na aba "Acessos". A aba "Resumo" mostra os totais, que são recalculados sozinhos.
 * Nenhum nome, e-mail ou IP é recebido. Só quem tem acesso à planilha vê os dados.
 */

const FUSO = 'America/Sao_Paulo';
const CABECALHO = ['Data e hora', 'Computador (código)', 'Aba', 'Sistema', 'Navegador', 'Tipo',
  'Tela', 'Versão do painel', 'Origem', 'Idioma', 'Mês', 'Dia'];

function doPost(e) {
  let d = {};
  try { d = JSON.parse((e && e.postData && e.postData.contents) || '{}'); } catch (err) { d = {}; }
  const lock = LockService.getScriptLock();
  lock.waitLock(15000);
  try {
    const sh = prepararPlanilha();
    const agora = new Date();
    sh.appendRow([agora, limpo(d.dispositivo), limpo(d.casa), limpo(d.sistema), limpo(d.navegador),
      limpo(d.tipo), limpo(d.tela), limpo(d.versao), limpo(d.origem), limpo(d.idioma),
      Utilities.formatDate(agora, FUSO, 'yyyy-MM'), Utilities.formatDate(agora, FUSO, 'yyyy-MM-dd')]);
  } finally {
    lock.releaseLock();
  }
  return ContentService.createTextOutput('ok');
}

// Aberto no navegador, o endereço só confirma que o registro está no ar.
function doGet() {
  return ContentService.createTextOutput('Registro de acessos do Monitor Legislativo: em funcionamento.');
}

// Texto curto e sem fórmulas (um valor iniciado por = + - @ seria lido como fórmula).
function limpo(v) {
  let s = String(v == null ? '' : v).replace(/[\r\n\t]+/g, ' ').trim().slice(0, 120);
  if (/^[=+\-@]/.test(s)) s = "'" + s;
  return s;
}

// Cria as abas na primeira vez. Pode ser executada à mão pelo editor.
function prepararPlanilha() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sh = ss.getSheetByName('Acessos');
  if (sh) return sh;
  ss.setSpreadsheetTimeZone(FUSO);
  sh = ss.insertSheet('Acessos');
  sh.getRange(1, 1, 1, CABECALHO.length).setValues([CABECALHO]).setFontWeight('bold').setBackground('#e8eef7');
  sh.setFrozenRows(1);
  sh.getRange('A:A').setNumberFormat('dd/mm/yyyy hh:mm:ss');
  sh.getRange('B:L').setNumberFormat('@');
  sh.setColumnWidth(1, 150); sh.setColumnWidth(2, 150);
  montarResumo();
  const vazia = ss.getSheetByName('Página1') || ss.getSheetByName('Sheet1');
  if (vazia && vazia.getLastRow() === 0 && ss.getSheets().length > 3) ss.deleteSheet(vazia);
  return sh;
}

// (Re)monta as abas "Resumo" e "Por computador" e apaga as linhas de teste da instalação.
// Executar à mão pelo editor depois de atualizar o script; os registros de acesso são preservados.
// registros da instalação (linha vazia, teste manual e navegador usado no teste da página online)
const TESTES = ['', 'TESTE000', '731W2T03'];

function montarResumo() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  const sh = ss.getSheetByName('Acessos');
  if (sh) {
    const n = sh.getLastRow() - 1;
    if (n > 0) {
      const cod = sh.getRange(2, 2, n, 1).getValues();
      for (let i = n - 1; i >= 0; i--) {
        const c = String(cod[i][0]);
        if (TESTES.indexOf(c) >= 0) sh.deleteRow(i + 2);
      }
    }
  }
  ['Resumo', 'Por computador'].forEach(function (nome) { const a = ss.getSheetByName(nome); if (a) ss.deleteSheet(a); });

  const r = ss.insertSheet('Resumo', 0);
  r.getRange('A1').setValue('Acessos ao Monitor Legislativo').setFontSize(14).setFontWeight('bold');
  r.getRange('A2').setValue('"Computador" = navegador (Chrome e Edge no mesmo computador contam como dois; janela anônima ou limpeza do navegador gera um código novo).')
    .setFontColor('#666666');
  const totais = [
    ['Acessos hoje', '=COUNTIF(Acessos!A2:A,">="&TODAY())'],
    ['Computadores distintos hoje', '=COUNTUNIQUEIFS(Acessos!B2:B,Acessos!A2:A,">="&TODAY())'],
    ['Acessos nos últimos 7 dias', '=COUNTIF(Acessos!A2:A,">="&(TODAY()-6))'],
    ['Computadores distintos em 7 dias', '=COUNTUNIQUEIFS(Acessos!B2:B,Acessos!A2:A,">="&(TODAY()-6))'],
    ['Acessos nos últimos 30 dias', '=COUNTIF(Acessos!A2:A,">="&(TODAY()-29))'],
    ['Computadores distintos em 30 dias', '=COUNTUNIQUEIFS(Acessos!B2:B,Acessos!A2:A,">="&(TODAY()-29))'],
    ['Total de acessos', '=COUNTA(Acessos!A2:A)'],
    ['Computadores distintos (total)', '=COUNTUNIQUE(Acessos!B2:B)']
  ];
  totais.forEach(function (t, i) {
    r.getRange(4 + i, 1).setValue(t[0]).setFontWeight('bold');
    formula(r.getRange(4 + i, 2), t[1]);
  });

  titulo(r, 'D3', 'Por mês');
  formula(r.getRange('D4'), '=QUERY(Acessos!A2:L,"select K, count(A) where K <> \'\' group by K order by K desc label K \'Mês\', count(A) \'Acessos\'",0)');
  formula(r.getRange('F4'), '=QUERY(UNIQUE(FILTER(HSTACK(Acessos!K2:K,Acessos!B2:B),Acessos!K2:K<>"")),"select count(Col2) group by Col1 order by Col1 desc label count(Col2) \'Computadores distintos\'",0)');

  titulo(r, 'H3', 'Por dia (últimos 31 dias com acesso)');
  formula(r.getRange('H4'), '=QUERY(Acessos!A2:L,"select L, count(A) where L <> \'\' group by L order by L desc limit 31 label L \'Dia\', count(A) \'Acessos\'",0)');
  formula(r.getRange('J4'), '=QUERY(UNIQUE(FILTER(HSTACK(Acessos!L2:L,Acessos!B2:B),Acessos!L2:L<>"")),"select count(Col2) group by Col1 order by Col1 desc limit 31 label count(Col2) \'Computadores distintos\'",0)');

  titulo(r, 'L3', 'Por aba');
  formula(r.getRange('L4'), '=QUERY(Acessos!A2:L,"select C, count(A) where C <> \'\' group by C order by count(A) desc label C \'Aba\', count(A) \'Acessos\'",0)');
  r.setColumnWidth(1, 230);
  [4, 5, 6, 8, 9, 10, 12, 13].forEach(function (c) { r.setColumnWidth(c, 110); });

  // lista de computadores, em aba própria (cresce para baixo sem invadir os outros quadros)
  const pc = ss.insertSheet('Por computador', 1);
  titulo(pc, 'A1', 'Por computador (mais recente primeiro)');
  formula(pc.getRange('A2'), '=QUERY(Acessos!A2:L,"select B, D, E, F, count(A), min(A), max(A) where B <> \'\' group by B, D, E, F order by max(A) desc label B \'Computador (código)\', D \'Sistema\', E \'Navegador\', F \'Tipo\', count(A) \'Acessos\', min(A) \'Primeiro acesso\', max(A) \'Último acesso\'",0)');
  pc.getRange('F3:G').setNumberFormat('dd/mm/yyyy hh:mm');
  pc.setColumnWidth(1, 160); pc.setColumnWidth(6, 140); pc.setColumnWidth(7, 140);
}

// Grava a fórmula com vírgulas; se a planilha usar ";" (português), regrava com ponto e vírgula.
function formula(celula, f) {
  celula.setFormula(f);
  SpreadsheetApp.flush();
  if (/^#ERRO/.test(celula.getDisplayValue())) {
    let fora = true, out = '';
    for (const ch of f) { if (ch === '"') fora = !fora; out += (fora && ch === ',') ? ';' : ch; }
    celula.setFormula(out);
  }
}

function titulo(r, celula, texto) {
  r.getRange(celula).setValue(texto).setFontWeight('bold').setFontColor('#1a4f8b');
}