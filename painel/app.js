/* Monitor Legislativo – painel (funciona abrindo index.html direto, sem servidor) */
(function () {
  'use strict';
  const $ = (s) => document.querySelector(s);
  const arr = (x) => (Array.isArray(x) ? x : []);
  const SUFIXO = window.VERSAO ? '?v=' + window.VERSAO : '';  // evita cópias antigas guardadas pelo navegador

  // ------------------------------------------------------------------ casa legislativa (Câmara Municipal, Câmara dos Deputados, Senado)
  const CASAS = {
    cmpa: { nome: 'Câmara Municipal de Porto Alegre', arq: 'CMPA', site: 'no site da Câmara Municipal',
      sub: 'Projetos em tramitação, alterações recentes e matérias de interesse da Procuradoria-Geral do Município de Porto Alegre',
      fonte: 'Dados extraídos de <a href="https://www.camarapoa.rs.gov.br/processos" target="_blank" rel="noopener">camarapoa.rs.gov.br/processos</a>.' },
    cd: { nome: 'Câmara dos Deputados', arq: 'Camara-dos-Deputados', site: 'no site da Câmara dos Deputados',
      sub: 'Todas as proposições em tramitação, alterações recentes e matérias de interesse da Procuradoria-Geral do Município de Porto Alegre',
      fonte: 'Dados obtidos do serviço de <a href="https://dadosabertos.camara.leg.br" target="_blank" rel="noopener">Dados Abertos da Câmara dos Deputados</a>.' },
    sf: { nome: 'Senado Federal', arq: 'Senado', site: 'no site do Senado Federal',
      sub: 'Todas as proposições em tramitação, alterações recentes e matérias de interesse da Procuradoria-Geral do Município de Porto Alegre',
      fonte: 'Dados obtidos do serviço de <a href="https://legis.senado.leg.br/dadosabertos" target="_blank" rel="noopener">Dados Abertos do Senado Federal</a>.' },
    cn: { nome: 'Congresso Nacional', arq: 'Congresso-Nacional', site: 'no site do Congresso Nacional',
      sub: 'Medidas provisórias, projetos e vetos em tramitação no Congresso Nacional (sessões conjuntas), alterações recentes e matérias de interesse da Procuradoria-Geral do Município de Porto Alegre',
      fonte: 'Dados obtidos do serviço de <a href="https://legis.senado.leg.br/dadosabertos" target="_blank" rel="noopener">Dados Abertos do Senado Federal</a>, que também publica as matérias do Congresso Nacional.' },
  };
  const qsCasa = new URLSearchParams(location.search).get('casa');
  let CASA = qsCasa || (function () { try { return localStorage.getItem('monitorLegCasa'); } catch (e) { return null; } })() || 'cmpa';
  if (!CASAS[CASA]) CASA = 'cmpa';
  try { localStorage.setItem('monitorLegCasa', CASA); } catch (e) { /* ignorado */ }
  const FED = CASA !== 'cmpa';
  const C = CASAS[CASA];
  const DF = window.DADOS_FEDERAL;
  const daCasa = (p) => (p.casa || 'cmpa') === CASA;
  // catálogo completo da casa federal: todas as proposições, com os dados essenciais. As de interesse da PGM
  // têm também a leitura detalhada (documentos, tramitação, textos) em DADOS_FEDERAL, que prevalece.
  const CAT = FED && window.CATALOGO && window.CATALOGO.casa === CASA ? window.CATALOGO : null;
  function doCatalogo(l) {
    const [cod, tipo, numero, ano, ementa, autores, situacao, orgao, ultTram, andamento, abertura, teor, cat, lei, temas, codMateria, docUlt] = l;
    const sf = CASA === 'sf' || CASA === 'cn';   // o Congresso Nacional usa as páginas e documentos do Senado
    const url = sf ? `https://www25.senado.leg.br/web/atividade/materias${codMateria ? '/-/materia/' + codMateria : ''}`
      : `https://www.camara.leg.br/proposicoesWeb/fichadetramitacao?idProposicao=${cod}`;
    const urlDoc = (x) => (!x || /^http/.test(x) ? x : (sf ? 'https://legis.senado.gov.br/sdleg-getter/dadosabertos/documento/' : 'https://www.camara.leg.br/proposicoesWeb/prop_mostrarintegra?codteor=') + x);
    const materia = `${tipo} ${numero}/${ano}`; const docs = [];
    if (docUlt && docUlt !== teor) docs.push({ tipo: 'Último andamento', t: andamento, u: urlDoc(docUlt), data: ultTram });
    if (teor) docs.push({ tipo: 'Proposição', t: `Inteiro teor – ${materia}`, u: urlDoc(teor), data: abertura });
    const r = CAT.relev[cod]; const enc = cat === 'A' || cat === 'X';
    return { id: `${CASA}-${cod}`, casa: CASA, catalogo: true, tipo, numero, ano, materia, proc: `${numero}/${ano}`, ementa, autores, situacao, localizacao: orgao,
      ultTram, abertura, url, docs, tram: andamento && !sf ? [{ data: ultTram, orgao, desc: andamento }] : [], temas: temas ? temas.split('|') : [], natureza: '', indexacao: '',
      ativo: !enc, aguardando: cat === 'G', cat: cat === 'T' ? 'tramitacao' : cat === 'X' ? 'arquivado' : 'aprovado',
      lei: lei ? { t: lei, u: url } : null, dataDesfecho: enc ? ultTram : '',
      desfecho: cat === 'A' ? 'Aprovado' + (lei ? ' – ' + lei : '') : cat === 'G' ? 'Aprovado – aguardando sanção/promulgação' : cat === 'X' ? situacao : '',
      relev: r ? { nivel: r[0], score: r[1], motivos: r.slice(2).map((m) => ({ motivo: m[0], termo: m[1], fonte: 'ementa' })) } : undefined };
  }
  function juntarCatalogo() {
    const processos = arr(DF && DF.processos).filter(daCasa);
    let evs = arr(DF && DF.eventos).filter((e) => String(e.id).startsWith(CASA + '-'));
    if (CAT) {
      const detalhados = new Set(processos.map((p) => String(p.id)));
      CAT.linhas.forEach((l) => { if (!detalhados.has(`${CASA}-${l[0]}`)) processos.push(doCatalogo(l)); });
      evs = evs.concat(CAT.eventos.filter((e) => !detalhados.has(e[2])).map((e) => ({ data: e[0], coleta: e[1], id: e[2], tipo: e[3], desc: e[4], inicial: !!e[5],
        url: e[6] ? (/^http/.test(e[6]) ? e[6] : 'https://www.camara.leg.br/proposicoesWeb/prop_mostrarintegra?codteor=' + e[6]) : undefined })));
    }
    return Object.assign({}, DF || { ultimaColeta: CAT.coleta }, { processos, eventos: evs });
  }
  const D = !FED ? window.DADOS : ((DF || CAT) && juntarCatalogo());
  document.querySelectorAll('.casas a').forEach((a) => {
    a.classList.toggle('ativa', a.dataset.casa === CASA);
    a.addEventListener('click', () => { try { localStorage.setItem('monitorLegCasa', a.dataset.casa); } catch (e) { /* ignorado */ } });
  });
  (function contarCasas() {
    const emTr = (p) => p.ativo && (!p.cat || p.cat === 'tramitacao' || p.aguardando);
    const n = { cmpa: window.DADOS ? arr(window.DADOS.processos).filter(emTr).length : 0 };
    const R = window.CATALOGO_RESUMO || {};
    ['cd', 'sf', 'cn'].forEach((k) => { n[k] = R[k] || (DF ? arr(DF.processos).filter((p) => p.casa === k && emTr(p)).length : 0); });
    Object.keys(n).forEach((k) => { const el = document.getElementById('nCasa-' + k); if (el) el.textContent = n[k] ? `(${n[k].toLocaleString('pt-BR')})` : ''; });
  })();
  document.title = `Monitor Legislativo – ${C.nome}`;
  $('#subtitulo').textContent = C.sub;
  $('#fonteDados').innerHTML = C.fonte;
  if (FED) {
    $('#optPrevio').remove();
    $('#escopoIntegral').textContent = '(das proposições de interesse da PGM)';
    $('#fBusca').placeholder = 'Buscar por palavra, número, autor, órgão ou documento (use "aspas" para frase exata)';
  }
  const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const norm = (s) => String(s || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();
  const fmtData = (iso) => (iso && iso.length >= 10 ? `${iso.slice(8, 10)}/${iso.slice(5, 7)}/${iso.slice(0, 4)}` : '');
  const POR_PAGINA = 40;
  const ROMANO = /^(?=[MDCLXVI])M{0,3}(CM|CD|D?C{0,3})(XC|XL|L?X{0,3})(IX|IV|V?I{0,3})$/;
  const SIGLAS = new Set('PGM IPTU ISSQN ISS ITBI BNDES SUS PPP CDA RPV LGBT LGBTQIA ONG ONGS CEP CNPJ CPF DMAE DMLU EPTC FASC PREVIMPA PROCEMPA CARRIS UFRGS PUCRS RS POA CMPA ECA CTB CF LC LOM PL PLL PLE PLCE PLCL PR PELO PDL SMF SMS SMED SMAMUS SMDS SMOI SMP SMTC SMSURB SMSEG SMDET CRAS CREAS CAPS UBS UPA EMEI EMEF EJA TEA TDAH HIV AIDS COVID MEI OAB STF STJ TJRS TCE MP CEEE CORSAN TRENSURB FURPGM CCHA TAC REURB ZEIS IPCA UFM URM CCJ CEFOR CUTHAB CECE COSMAM CEDECONDH'.split(' '));

  if (!D) {
    $('#lista').innerHTML = `<div class="vazio">Ainda não há dados${FED ? ' federais' : ''}. Execute <b>Atualizar-agora.bat</b> na pasta do sistema e recarregue esta página.</div>`;
    $('#infoColeta').textContent = 'Sem dados';
    return;
  }

  // ------------------------------------------------------------------ preparação
  // ordem decrescente de textos (datas ISO), bem mais rápida que localeCompare
  function desc(a, b) { a = a || ''; b = b || ''; return a < b ? 1 : a > b ? -1 : 0; }
  function preguicoso(o, campo, calc) {
    Object.defineProperty(o, campo, { configurable: true, enumerable: true, get() { const v = calc(); Object.defineProperty(o, campo, { value: v, writable: true, configurable: true, enumerable: true }); return v; } });
  }
  const procs = arr(D.processos).map((p) => {
    p.docs = arr(p.docs); p.tram = arr(p.tram); p.vot = arr(p.vot); p.temas = arr(p.temas);
    p.relev = p.relev || { nivel: 'nenhuma', score: 0, motivos: [] };
    p.relev.motivos = arr(p.relev.motivos);
    p.eventos = [];
    return p;
  });
  const porId = new Map(procs.map((p) => [String(p.id), p]));
  const eventos = arr(D.eventos);
  eventos.forEach((e) => { const p = porId.get(String(e.id)); if (p) p.eventos.push(e); });
  procs.forEach((p) => {
    if (p.eventos.length > 1) p.eventos.sort((a, b) => desc(a.data, b.data));
    // calculados só quando usados: no Congresso são dezenas de milhares de proposições
    preguicoso(p, 'ementaFmt', () => fraseado(p.ementa));
    preguicoso(p, 'busca', () => norm([p.materia, p.proc, p.tipo, p.sei, p.ementa, p.autores, p.situacao, p.localizacao, p.natureza, p.indexacao,
      p.tram.map((t) => t.desc || '').join(' '),
      p.temas.join(' '), p.relev.motivos.map((m) => m.motivo).join(' '), p.docs.map((d) => d.t + ' ' + d.tipo).join(' '),
      p.eventos.map((e) => e.desc).join(' '), p.desfecho, p.lei ? p.lei.t : ''].join(' | ')));
    p.numOrd = ordNumero(p.proc);
    // em tramitação = ativo e não encerrado (aprovados aguardando sanção continuam em tramitação)
    p.emTram = p.cat ? (p.ativo && (p.cat === 'tramitacao' || p.aguardando)) : p.ativo;
  });
  const dataUltimaColeta = (D.ultimaColeta || '').slice(0, 10);
  const ordRelev = { alta: 3, media: 2, baixa: 1, nenhuma: 0 };

  function ordNumero(proc) { const m = /(\d+)\/(\d+)/.exec(proc || ''); return m ? (+m[2]) * 100000 + (+m[1]) : 0; }

  // Converte ementas em CAIXA ALTA para frase legível, preservando siglas e numerais romanos.
  function fraseado(s) {
    s = String(s || '').trim();
    const letras = s.replace(/[^A-Za-zÀ-ÿ]/g, '');
    const maius = letras.replace(/[^A-ZÀ-Þ]/g, '').length;
    if (!letras.length || maius / letras.length < 0.7) return s;
    let out = s.toLowerCase().replace(/[A-Za-zÀ-ÿ0-9ºª$]+/g, (w) => {
      const W = w.toUpperCase();
      if (SIGLAS.has(W)) return W;
      if (W.length <= 6 && ROMANO.test(W) && W !== 'DI' && W !== 'MIL') return W;
      return w;
    });
    out = out.replace(/^(\W*)([a-zà-ÿ])/, (m, a, b) => a + b.toUpperCase());
    out = out.replace(/porto alegre/g, 'Porto Alegre').replace(/\brio grande do sul\b/g, 'Rio Grande do Sul')
      .replace(/\bbrasil\b/g, 'Brasil').replace(/\buniao\b/g, 'União').replace(/\blei org[aâ]nica\b/g, (m) => m.replace(/^l/, 'L').replace(/ o/, ' O'))
      .replace(/\blei complementar\b/g, 'Lei Complementar').replace(/\b(lei|decreto|resolução|resolucao|emenda à lei orgânica)( nº| n\.º| municipal)/g, (m, a, b) => a[0].toUpperCase() + a.slice(1) + b)
      .replace(/\bc[oó]digo tribut[aá]rio\b/g, (m) => 'C' + m.slice(1, 7) + 'T' + m.slice(8))
      .replace(/\bn° /g, 'nº ');
    return out;
  }

  // ------------------------------------------------------------------ estado da UI
  const st = { aba: 'alteracoes', limite: POR_PAGINA, q: '' };  // q = pesquisa aplicada (botão Pesquisar)
  const F = {
    busca: $('#fBusca'), periodo: $('#fPeriodo'), alteracao: $('#fAlteracao'), tipo: $('#fTipo'),
    relev: $('#fRelev'), tema: $('#fTema'), ordem: $('#fOrdem'), escopo: $('#fEscopo'), inativos: $('#fInativos'), integral: $('#fIntegral'), ano: $('#fAno'),
  };
  [...new Set(procs.filter((p) => p.cat === 'aprovado' || p.cat === 'arquivado').map((p) => (p.dataDesfecho || p.ultTram || '').slice(0, 4)).filter(Boolean))]
    .sort().reverse().forEach((a) => F.ano.insertAdjacentHTML('beforeend', `<option value="${a}">${a}</option>`));

  // opções dinâmicas
  const tipos = [...new Set(procs.map((p) => p.tipo).filter(Boolean))].sort();
  const NOMES_TIPO = FED
    ? { PEC: 'PEC – Proposta de Emenda à Constituição', PL: 'PL – Projeto de Lei', PLP: 'PLP – Projeto de Lei Complementar', PLS: 'PLS – Projeto de Lei do Senado', PDL: 'PDL – Projeto de Decreto Legislativo', MPV: 'MPV – Medida Provisória', PLV: 'PLV – Projeto de Lei de Conversão', PLN: 'PLN – Projeto de Lei do Congresso Nacional', PLC: 'PLC – Projeto de Lei da Câmara', PDC: 'PDC – Projeto de Decreto Legislativo (até 2019)', PDS: 'PDS – Projeto de Decreto Legislativo (Senado)', PRC: 'PRC – Projeto de Resolução da Câmara', PRS: 'PRS – Projeto de Resolução do Senado', PDN: 'PDN – Projeto de Decreto Legislativo (Congresso)', PRN: 'PRN – Projeto de Resolução do Congresso', VET: 'VET – Veto', SUG: 'SUG – Sugestão Legislativa' }
    : { PLL: 'PLL – Projeto de Lei do Legislativo', PLCL: 'PLCL – Lei Complementar do Legislativo', PLE: 'PLE – Projeto de Lei do Executivo', PLCE: 'PLCE – Lei Complementar do Executivo', PR: 'PR – Projeto de Resolução', PELO: 'PELO – Emenda à Lei Orgânica', PDL: 'PDL – Decreto Legislativo' };
  tipos.forEach((t) => F.tipo.insertAdjacentHTML('beforeend', `<option value="${esc(t)}">${esc(NOMES_TIPO[t] || t)}</option>`));
  const temas = [...new Set(procs.flatMap((p) => p.temas))].sort();
  temas.forEach((t) => F.tema.insertAdjacentHTML('beforeend', `<option value="${esc(t)}">${esc(t)}</option>`));

  // ------------------------------------------------------------------ situação da atualização
  // A coleta roda nos dias úteis às 09:00 (horário de Brasília). Feriados não são considerados.
  const HORA_COLETA = (D.status && D.status.horario) || '09:00';
  function agoraBrasilia() {
    const f = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Sao_Paulo', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });
    const p = Object.fromEntries(f.formatToParts(new Date()).map((x) => [x.type, x.value]));
    return { data: `${p.year}-${p.month}-${p.day}`, hm: `${p.hour}:${p.minute}` };
  }
  const diaUtil = (iso) => { const d = new Date(iso + 'T12:00:00Z').getUTCDay(); return d >= 1 && d <= 5; };
  const somaDias = (iso, n) => { const d = new Date(iso + 'T12:00:00Z'); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
  const utilAnterior = (iso) => { let d = somaDias(iso, -1); while (!diaUtil(d)) d = somaDias(d, -1); return d; };
  const utilSeguinte = (iso) => { let d = somaDias(iso, 1); while (!diaUtil(d)) d = somaDias(d, 1); return d; };
  const NOME_DIA = ['domingo', 'segunda-feira', 'terça-feira', 'quarta-feira', 'quinta-feira', 'sexta-feira', 'sábado'];
  const nomeDia = (iso) => NOME_DIA[new Date(iso + 'T12:00:00Z').getUTCDay()];

  function situacaoAtualizacao() {
    const a = agoraBrasilia();
    const ult = (D.ultimaColeta || '').slice(0, 10);
    const hojeUtil = diaUtil(a.data);
    const jaPassouHora = a.hm >= HORA_COLETA;
    const esperada = hojeUtil && jaPassouHora ? a.data : utilAnterior(a.data);
    const proxima = hojeUtil && !jaPassouHora ? a.data : utilSeguinte(a.data);
    const proximaTxt = proxima === a.data ? `hoje às ${HORA_COLETA}` : `${nomeDia(proxima)}, ${fmtData(proxima)}, às ${HORA_COLETA}`;
    if (ult && ult >= esperada) return { nivel: 'ok', rotulo: 'Atualizado', texto: `A coleta prevista para ${esperada === a.data ? 'hoje' : nomeDia(esperada) + ' (' + fmtData(esperada) + ')'} foi feita.`, proximaTxt };
    // dias úteis sem coleta, de depois da última até a esperada
    let perdidos = 0; if (ult) { let d = ult; while (d < esperada) { d = somaDias(d, 1); if (diaUtil(d)) perdidos++; } } else perdidos = 99;
    const minutos = (h) => +h.slice(0, 2) * 60 + +h.slice(3, 5);
    if (perdidos === 1 && esperada === a.data && minutos(a.hm) - minutos(HORA_COLETA) < 120) {
      return { nivel: 'aguard', rotulo: 'Coleta de hoje pendente', texto: `A coleta de hoje (${HORA_COLETA}) ainda não foi publicada. Ela leva de 40 minutos a 1 hora; se o computador estava desligado ou em repouso no horário, começa em até 30 minutos depois de ligado.`, proximaTxt };
    }
    return { nivel: 'atraso', rotulo: perdidos >= 99 ? 'Sem coleta' : `Atrasado · ${perdidos} dia${perdidos > 1 ? 's' : ''} út${perdidos > 1 ? 'eis' : 'il'}`,
      texto: `${perdidos >= 99 ? 'Nenhuma coleta registrada.' : `Faltam ${perdidos} coleta${perdidos > 1 ? 's' : ''} de dia útil desde ${fmtData(ult)}.`} Verifique se o computador onde o sistema está instalado está ligado e com internet, ou execute <code>Atualizar-agora.bat</code> nele.`, proximaTxt };
  }

  // Andamento informado pelo computador da coleta (estado/atualizacao.json no GitHub), consultado a cada 2 minutos.
  const URL_ANDAMENTO = 'https://raw.githubusercontent.com/cesilveira/monitor-legislativo-cmpa/main/estado/atualizacao.json';
  let ANDAMENTO = null;
  const horaBrasilia = (iso) => new Date(iso).toLocaleTimeString('pt-BR', { timeZone: 'America/Sao_Paulo', hour: '2-digit', minute: '2-digit' });
  function andamento() {
    const a = ANDAMENTO; if (!a || !a.inicio) return null;
    const desde = (Date.now() - new Date(a.registrado || a.inicio).getTime()) / 60000;
    const hoje = agoraBrasilia().data;
    const diaInicio = new Date(a.inicio).toLocaleDateString('en-CA', { timeZone: 'America/Sao_Paulo' });
    if (a.situacao === 'em andamento' && desde < 240) return { tipo: 'andamento', hora: horaBrasilia(a.inicio), etapa: a.etapa || '' };
    if (a.situacao === 'falhou' && diaInicio === hoje) return { tipo: 'falhou', hora: horaBrasilia(a.inicio), etapa: a.etapa || '' };
    return null;
  }
  function situacaoComAndamento() {
    const s = situacaoAtualizacao(); const an = andamento();
    if (an && an.tipo === 'andamento') return Object.assign({}, s, { nivel: 'andam', rotulo: `Atualizando agora · desde ${an.hora}`,
      texto: `A atualização de hoje começou às ${an.hora} e está em andamento (etapa: ${esc(an.etapa)}). Ela costuma levar de 40 minutos a 1 hora. Quando os dados novos forem publicados, aparecerá aqui o aviso <b>Há dados novos</b>.` });
    if (an && an.tipo === 'falhou' && s.nivel !== 'ok') return Object.assign({}, s, { texto: `${s.texto}<br>A tentativa de hoje, iniciada às ${an.hora}, não terminou (${esc(an.etapa)}). O computador da coleta tenta de novo automaticamente a cada 30 minutos.` });
    return s;
  }
  function desenharPill() {
    const s = situacaoComAndamento(); const b = $('#btnStatus');
    const pend = (D.status && D.status.textosPendentes) || 0;
    b.className = `pill-status st-${s.nivel}`;
    b.innerHTML = `<span class="st-bola"></span>${esc(s.rotulo)}${pend && s.nivel !== 'andam' ? ` · ${pend.toLocaleString('pt-BR')} textos pendentes` : ''}`;
    const dlg = $('#dlgStatus'); if (dlg && dlg.open) $('#statusCorpo').innerHTML = htmlStatus();
  }
  function consultarAndamento() {
    fetch(`${URL_ANDAMENTO}?t=${Date.now()}`, { cache: 'no-store' }).then((r) => (r.ok ? r.json() : null))
      .then((j) => { ANDAMENTO = j; desenharPill(); }).catch(() => {});
  }

  function htmlStatus() {
    const s = situacaoComAndamento(); const st0 = D.status || {};
    const uc = D.ultimaColeta || '';
    const tot = (st0.textosOk || 0) + (st0.textosVazios || 0) + (st0.textosPendentes || 0);
    const pct = tot ? Math.round(100 * ((st0.textosOk || 0) + (st0.textosVazios || 0)) / tot) : 100;
    let h = `<div class="st-linha st-${s.nivel}"><span class="st-bola"></span><div><b>${esc(s.rotulo)}</b><br>${s.texto}</div></div>
      <table class="st-tab"><tbody>
        <tr><th>Última coleta publicada</th><td>${fmtData(uc)} ${esc(uc.slice(11, 16))}</td></tr>
        <tr><th>Próxima coleta</th><td>${esc(s.proximaTxt)} <span class="ini">(segunda a sexta; feriados não são considerados)</span></td></tr>
        ${FED && !('textosOk' in st0) ? '' : `<tr><th>Textos integrais</th><td>${tot ? `<div class="st-barra"><span style="width:${pct}%"></span></div>
          ${(st0.textosOk || 0).toLocaleString('pt-BR')} lidos · ${(st0.textosVazios || 0).toLocaleString('pt-BR')} digitalizados (sem texto legível) · <b>${(st0.textosPendentes || 0).toLocaleString('pt-BR')} pendentes</b>
          ${st0.textosPendentes ? '<br><span class="ini">Os pendentes são lidos nas próximas coletas. Enquanto isso, a busca no texto integral e a detecção de honorários não alcançam esses documentos.</span>' : ''}` : 'sem informação (será exibido após a próxima coleta)'}</td></tr>`}
      </tbody></table>`;
    const ex = arr(D.execucoes);
    if (ex.length) {
      if (FED) h += `<h3>Últimas execuções</h3><table class="tram"><thead><tr><th>Início</th><th>Proposições lidas</th><th>Falhas de leitura</th><th>Novidades</th></tr></thead><tbody>${ex.slice(0, 10).map((x) =>
        `<tr><td>${fmtData(x.inicio)} ${esc(String(x.inicio || '').slice(11, 16))}</td><td>${esc(x.processos)}</td><td class="${+x.falhasLeitura ? 'st-ruim' : ''}">${esc(x.falhasLeitura)}</td><td>${esc(x.novidades)}</td></tr>`).join('')}</tbody></table>
        <p class="ini">Detalhes no computador do sistema: pasta <code>dados\\logs</code> (arquivos coleta-federal-…).</p>`;
      else h += `<h3>Últimas execuções</h3><table class="tram"><thead><tr><th>Início</th><th>Tipo</th><th>Processos lidos</th><th>Falhas de leitura</th><th>Textos extraídos</th><th>Falhas de texto</th></tr></thead><tbody>${ex.slice(0, 10).map((x) =>
        `<tr><td>${fmtData(x.inicio)} ${esc(String(x.inicio || '').slice(11, 16))}</td><td>${x.tipo === 'textos' ? 'Só textos' : 'Coleta' + (x.semTextos ? ' (sem textos)' : '')}</td><td>${x.tipo === 'textos' ? '—' : esc(x.processos)}</td>
        <td class="${x.falhasLeitura ? 'st-ruim' : ''}">${x.tipo === 'textos' ? '—' : esc(x.falhasLeitura)}</td><td>${esc(x.textosExtraidos)}</td><td class="${x.falhasTextos ? 'st-ruim' : ''}">${esc(x.falhasTextos)}</td></tr>`).join('')}</tbody></table>
        <p class="ini">Coletas que falham antes do fim não aparecem aqui; o atraso é indicado pela data da última coleta. Detalhes no computador do sistema: pasta <code>dados\\logs</code>.</p>`;
    }
    return h;
  }

  // cabeçalho
  (function () {
    const uc = D.ultimaColeta || '';
    let h = `Última coleta: <b>${fmtData(uc)} ${esc(uc.slice(11, 16))}</b>`;
    if (D.inicioMonitoramento) h += `<br>Monitorando desde ${fmtData(D.inicioMonitoramento)}`;
    $('#infoColeta').innerHTML = h;
    desenharPill();
    $('#btnStatus').addEventListener('click', () => { $('#statusCorpo').innerHTML = htmlStatus(); $('#dlgStatus').showModal(); });
    consultarAndamento(); setInterval(consultarAndamento, 120000);
  })();

  // ------------------------------------------------------------------ filtros
  function corte() {
    const v = F.periodo.value;
    if (v === 'tudo') return () => true;
    if (v === 'ultima') return (e) => e.coleta === dataUltimaColeta && !e.inicial;
    const d = new Date(); d.setDate(d.getDate() - (+v)); const lim = d.toISOString().slice(0, 10);
    return (e) => (e.data || '') >= lim;
  }
  function filtroAlteracao(e) {
    const v = F.alteracao.value; const td = e.tipoDoc || '';
    if (!v) return true;
    if (v === 'doc') return e.tipo === 'novo_documento';
    if (v === 'doc_previo') return e.tipo === 'novo_documento' && /prévio|Procuradoria/i.test(td);
    if (v === 'doc_comissao') return e.tipo === 'novo_documento' && /comiss/i.test(td);
    if (v === 'doc_emenda') return e.tipo === 'novo_documento' && /emenda|substitutivo/i.test(td);
    if (v === 'doc_veto') return e.tipo === 'novo_documento' && /veto/i.test(td);
    return e.tipo === v;
  }
  function termos() {
    const q = st.q; const out = [];
    q.replace(/"([^"]+)"|(\S+)/g, (m, a, b) => { const t = norm(a || b); if (t.length) out.push(t); });
    return out;
  }

  // ------------------------------------------------------------------ projetos acompanhados (marcados pelo usuário)
  const CHAVE_SEG = 'monitorLegSeguidos';
  let seguidos = new Set();
  try { seguidos = new Set(JSON.parse(localStorage.getItem(CHAVE_SEG) || '[]').map(String)); } catch (e) { /* ignorado */ }
  // devolve false se o navegador não permitir gravar (ex.: armazenamento bloqueado)
  const salvarSeguidos = () => {
    try {
      localStorage.setItem(CHAVE_SEG, JSON.stringify([...seguidos]));
      if (navigator.storage && navigator.storage.persist) navigator.storage.persist().catch(() => {});  // pede ao navegador que não descarte a lista
      return true;
    } catch (e) { return false; }
  };
  // link pessoal: a lista vai depois do "#", parte do endereço que o navegador não envia ao servidor
  const linkSeguidos = () => `${location.origin === 'null' || location.protocol === 'file:' ? 'https://cesilveira.github.io/monitor-legislativo-cmpa/' : location.origin + location.pathname}#lista=${[...seguidos].join(',')}`;
  let importados = 0;
  function importarDoLink() {
    const m = /^#lista=([\w,-]+)$/.exec(decodeURIComponent(location.hash || '')); if (!m) return false;
    // o mesmo link só é aplicado uma vez por navegador, para não devolver projetos já desmarcados
    try { if (localStorage.getItem('monitorLegLink') === m[1] && localStorage.getItem(CHAVE_SEG)) return false; localStorage.setItem('monitorLegLink', m[1]); } catch (e) { /* ignorado */ }
    m[1].split(',').filter((id) => /^((cd|sf)-)?\d+$/.test(id)).forEach((id) => { if (!seguidos.has(id)) { seguidos.add(id); importados++; } });
    salvarSeguidos();
    return true;
  }
  importarDoLink();
  window.addEventListener('hashchange', () => { if (importarDoLink()) { toast(`${importados} projeto(s) recebido(s) pelo link.`); setAba('seguidos'); } });
  const segue = (p) => seguidos.has(String(p.id));
  const nSeg = () => procs.filter(segue).length;  // só os desta casa legislativa

  // ------------------------------------------------------------------ texto integral (carregado sob demanda)
  let TEXTOS = null; let carregandoTextos = false;
  function carregarTextos() {
    if (TEXTOS || carregandoTextos) return;
    carregandoTextos = true; $('#statusTexto').textContent = 'carregando textos…';
    const s = document.createElement('script'); s.src = (FED ? 'textos-federal.js' : 'textos.js') + SUFIXO;
    s.onload = () => { TEXTOS = window.TEXTOS || {}; carregandoTextos = false; $('#statusTexto').textContent = `${Object.keys(TEXTOS).length} projetos com texto`; render(); };
    s.onerror = () => { carregandoTextos = false; $('#statusTexto').textContent = 'textos ainda não disponíveis'; F.integral.checked = false; };
    document.head.appendChild(s);
  }
  const textoDe = (p) => (TEXTOS && F.integral.checked && TEXTOS[p.id]) || '';
  function trechoIntegral(p, tt) {
    const t = textoDe(p); if (!t || !tt.length) return '';
    const termo = tt.find((x) => !p.busca.includes(x) && t.includes(x)) || tt.find((x) => t.includes(x));
    if (!termo) return '';
    const i = t.indexOf(termo); const a = Math.max(0, i - 120); const b = Math.min(t.length, i + termo.length + 120);
    return (a > 0 ? '…' : '') + t.slice(a, b) + (b < t.length ? '…' : '');
  }

  function filtrar() {
    const noPeriodo = corte();
    const tt = termos();
    const relMin = { alta: 3, media: 2, baixa: 1 }[F.relev.value] || 0;
    const res = [];
    const encerradoAba = st.aba === 'aprovados' || st.aba === 'arquivados';
    for (const p of procs) {
      const seg = st.aba === 'seguidos';
      if (seg && !segue(p)) continue;
      if (st.aba === 'aprovados' && p.cat !== 'aprovado') continue;
      if (st.aba === 'arquivados' && p.cat !== 'arquivado') continue;
      if (encerradoAba && F.ano.value && !(p.dataDesfecho || p.ultTram || '').startsWith(F.ano.value)) continue;
      if (st.aba === 'alteracoes' && !p.ativo && !F.inativos.checked && !p.eventos.some((e) => e.tipo === 'saiu_tramitacao' && noPeriodo(e))) continue;
      if ((st.aba === 'todos' || st.aba === 'pgm') && !p.emTram && !F.inativos.checked) continue;
      p.evPeriodo = p.eventos.filter((e) => noPeriodo(e) && filtroAlteracao(e));
      if (st.aba === 'alteracoes' && !p.evPeriodo.length) continue;
      if (st.aba !== 'alteracoes' && F.alteracao.value && !p.evPeriodo.length) continue;
      if (st.aba === 'pgm' && ordRelev[p.relev.nivel] < 2 && relMin < 1) continue;
      if (relMin && ordRelev[p.relev.nivel] < relMin) continue;
      if (F.relev.value === 'docs' && !p.docs.some((d) => d.pgm)) continue;
      if (F.tipo.value && p.tipo !== F.tipo.value) continue;
      if (F.tema.value && !p.temas.includes(F.tema.value)) continue;
      if (tt.length) { const ti = textoDe(p); if (!tt.every((t) => p.busca.includes(t) || (ti && ti.includes(t)))) continue; }
      res.push(p);
    }
    const o = F.ordem.value;
    const ultEv = (p) => (p.evPeriodo[0] && p.evPeriodo[0].data) || (p.eventos[0] && p.eventos[0].data) || '';
    // pesquisa por número (ex.: PL 2318/2026): o próprio projeto vem antes dos que apenas o citam
    const num = (/\b0*(\d+)\/(\d{4}|\d{2})\b/.exec(st.q) || []).slice(1);
    const exato = (p) => { if (!num.length) return 0; const m = /0*(\d+)\/(\d+)/.exec(p.materia || ''); const n = /0*(\d+)\/(\d+)/.exec(p.proc || ''); return [m, n].some((x) => x && x[1] === num[0] && x[2].slice(-2) === num[1].slice(-2)) ? 1 : 0; };
    res.sort((a, b) => {
      if (num.length) { const d = exato(b) - exato(a); if (d) return d; }
      if (encerradoAba && o === 'alteracao') return desc(a.ultTram, b.ultTram) || b.numOrd - a.numOrd;
      if (o === 'relevancia') return (ordRelev[b.relev.nivel] - ordRelev[a.relev.nivel]) || (b.relev.score - a.relev.score) || desc(ultEv(a), ultEv(b));
      if (o === 'tramitacao') return desc(a.ultTram, b.ultTram);
      if (o === 'numero') return b.numOrd - a.numOrd;
      return desc(ultEv(a), ultEv(b)) || (ordRelev[b.relev.nivel] - ordRelev[a.relev.nivel]) || desc(a.ultTram, b.ultTram);
    });
    return res;
  }

  // ------------------------------------------------------------------ renderização
  function realcar(texto, tt) {
    const t = String(texto || '');
    if (!tt.length) return esc(t);
    // mapeia texto normalizado -> posições originais
    let n = ''; const mapa = [];
    for (let i = 0; i < t.length; i++) { const c = norm(t[i]); for (let k = 0; k < c.length; k++) { n += c[k]; mapa.push(i); } }
    const marcas = new Array(t.length).fill(false);
    for (const termo of tt) {
      let pos = n.indexOf(termo);
      while (pos >= 0) { for (let k = pos; k < pos + termo.length; k++) marcas[mapa[k]] = true; pos = n.indexOf(termo, pos + termo.length); }
    }
    let out = ''; let aberto = false;
    for (let i = 0; i < t.length; i++) {
      if (marcas[i] && !aberto) { out += '<mark>'; aberto = true; }
      if (!marcas[i] && aberto) { out += '</mark>'; aberto = false; }
      out += esc(t[i]);
    }
    return out + (aberto ? '</mark>' : '');
  }

  function destacarTermo(trecho, termo) {
    const t = String(trecho || ''); const k = String(termo || '');
    const i = k ? t.indexOf(k) : -1;
    return i < 0 ? esc(t) : esc(t.slice(0, i)) + '<mark>' + esc(k) + '</mark>' + esc(t.slice(i + k.length));
  }
  const ROTULO_RELEV = { alta: 'PGM · relação direta', media: 'PGM · relação indireta', baixa: 'PGM · relação remota' };
  function classeEvento(e) {
    if (e.tipo === 'novo_documento') {
      const td = e.tipoDoc || '';
      if (/prévio|Procuradoria/i.test(td)) return ['t-previo', 'Parecer prévio'];
      if (/comiss/i.test(td)) return ['t-comissao', 'Parecer comissão'];
      if (/emenda|substitutivo/i.test(td)) return ['t-emenda', td.split(' ')[0]];
      if (/veto/i.test(td)) return ['t-veto', 'Veto'];
      return ['t-doc', 'Documento'];
    }
    return ({ nova_tramitacao: ['t-tram', 'Tramitação'], mudanca_situacao: ['t-sit', 'Situação'], novo_processo: ['t-novo', 'Novo projeto'],
      nova_votacao: ['t-vot', 'Votação'], saiu_tramitacao: ['t-saiu', 'Saiu de tramitação'] })[e.tipo] || ['t-doc', e.tipo];
  }
  // selo de relação do documento com a PGM (d.pgm = { n: 'alta'|'media', m: [{motivo, termo, fonte, trecho}] })
  const seloDocPgm = (pg) => (pg ? `<span class="selo-doc ${pg.n}" title="${esc(pg.m.map((m) => m.motivo).join(' · '))}">PGM · ${pg.n === 'alta' ? 'direta' : 'indireta'}</span>` : '');
  function htmlEvento(e, tt, pgmDoc) {
    const [c, r] = classeEvento(e);
    const desc = e.url ? `<a href="${esc(e.url)}" target="_blank" rel="noopener">${realcar(e.desc, tt)}</a>` : realcar(e.desc, tt);
    return `<li class="ev"><span class="d">${fmtData(e.data)}</span><span class="t ${c}">${esc(r)}</span><span>${desc}${e.url && pgmDoc ? ' ' + seloDocPgm(pgmDoc.get(e.url)) : ''}${e.inicial ? ' <span class="ini" title="Registrado na carga inicial a partir do histórico de tramitação do site">(histórico)</span>' : ''}</span></li>`;
  }

  function seloDesfecho(p) {
    if (p.cat === 'aprovado') {
      if (p.lei) return `<span class="selo aprov" title="Aprovado – norma publicada">${esc(p.lei.t)}</span>`;
      return p.aguardando ? '<span class="selo aprov aguard" title="Aprovado em plenário; aguardando sanção ou promulgação">Aprovado · aguardando sanção</span>'
        : '<span class="selo aprov">Aprovado</span>';
    }
    if (p.cat === 'arquivado') return `<span class="selo arq">${esc((p.desfecho || 'Arquivado').replace(/ \(.*$/, ''))}</span>`;
    return !p.ativo ? '<span class="selo inativo">Fora de tramitação</span>' : '';
  }

  function cartao(p, tt) {
    const r = p.relev.nivel;
    const ehNovo = p.eventos.some((e) => e.tipo === 'novo_processo' && corte()(e));
    const evs = p.evPeriodo.length ? p.evPeriodo : [];
    const docsNovos = new Set(p.eventos.filter((e) => e.tipo === 'novo_documento' && corte()(e)).map((e) => e.url));
    const docsPgm = p.docs.filter((d) => d.pgm);
    const pgmDoc = new Map(docsPgm.map((d) => [d.u, d.pgm]));
    const sg = segue(p);
    let h = `<article class="card r-${r}${sg ? ' seguido' : ''}">
      <div class="card-topo">
        <button type="button" class="estrela${sg ? ' on' : ''}" data-seguir="${esc(p.id)}" title="${sg ? 'Deixar de acompanhar' : 'Acompanhar este projeto'}" aria-pressed="${sg}">${sg ? '★' : '☆'}</button>
        <a class="mat" href="${esc(p.url)}" target="_blank" rel="noopener" title="Abrir ${FED ? 'a proposição' : 'o processo'} ${C.site}">${esc(p.materia || 'Processo')}</a>
        ${FED ? `<span class="proc">${esc(p.natureza || '')}</span>${p.acompanhada ? '<span class="selo lista" title="Proposição da lista de acompanhamento federal (config\\federal.json)">Lista de acompanhamento</span>' : ''}`
        : `<span class="proc">PROC. ${esc(p.proc)}${p.sei ? ' · SEI ' + esc(p.sei) : ''}</span>`}
        ${r !== 'nenhuma' ? `<span class="selo ${r}">${ROTULO_RELEV[r]}</span>` : ''}
        ${ehNovo ? '<span class="selo novo">Novo</span>' : ''}
        ${seloDesfecho(p)}
        <span class="selo sit" title="Situação atual">${esc(p.situacao || '')}</span>
      </div>
      <p class="ementa">${realcar(p.ementaFmt, tt)}</p>
      ${p.cat === 'aprovado' || p.cat === 'arquivado' ? `<div class="desfecho d-${p.cat}${p.aguardando ? ' d-aguard' : ''}"><b>${p.cat === 'aprovado' ? 'Resultado' : 'Desfecho'}:</b> ${p.lei
        ? `Aprovado – <a href="${esc(p.lei.u)}" target="_blank" rel="noopener" title="Abrir o texto da norma publicada">${realcar(p.lei.t, tt)}</a>`
        : esc(p.desfecho || '')}</div>` : ''}
      <div class="meta">
        <span><b>Autoria:</b> ${realcar(p.autores, tt)}</span>
        ${FED ? '' : `<span><b>Natureza:</b> ${esc(p.natureza || '')}</span>`}
        ${FED && !p.localizacao ? '' : `<span><b>${FED ? 'Órgão atual' : 'Localização'}:</b> ${esc(p.localizacao || '')}</span>`}
        <span><b>Últ. tramitação:</b> ${fmtData(p.ultTram)}</span>
        <span><b>${FED ? 'Apresentação' : 'Abertura'}:</b> ${fmtData(p.abertura)}</span>
      </div>${FED && p.indexacao ? `<div class="meta"><span><b>Indexação:</b> ${realcar(p.indexacao, tt)}</span></div>` : ''}`;
    if (p.temas.length) h += `<div class="temas">${p.temas.map((t) => `<button type="button" class="tema" data-tema="${esc(t)}" title="Filtrar por este tema">${esc(t)}</button>`).join('')}</div>`;
    if (r !== 'nenhuma') {
      const cls = r === 'alta' ? '' : r === 'media' ? ' m' : ' b';
      h += `<div class="bloco pgm${cls}"><h4>Por que pode interessar à PGM</h4><ul>${p.relev.motivos.map((m) => m.fonte === 'lista'
        ? `<li>${esc(m.motivo)} <span class="termo">— ${esc(m.termo)}</span></li>`
        : m.fonte === 'texto'
        ? `<li>${esc(m.motivo)} <span class="termo">— encontrado no texto de <a href="${esc(m.url)}" target="_blank" rel="noopener">${esc(m.doc)}</a>:</span><blockquote class="trecho">${destacarTermo(m.trecho, m.termo)}</blockquote></li>`
        : `<li>${esc(m.motivo)} <span class="termo">— termo encontrado: “${esc(m.termo)}”</span></li>`).join('')}</ul></div>`;
    }
    const ti = trechoIntegral(p, tt);
    if (ti) h += `<div class="bloco integral"><h4>Encontrado no texto integral dos documentos</h4><blockquote class="trecho">${realcar(ti, tt)}</blockquote></div>`;
    if (evs.length) {
      const mostrar = evs.slice(0, 8);
      h += `<div class="bloco alt"><h4>Alterações no período (${evs.length})</h4><ul style="list-style:none;padding:0">${mostrar.map((e) => htmlEvento(e, tt, pgmDoc)).join('')}</ul>${evs.length > 8 ? `<div class="ini">… e mais ${evs.length - 8}</div>` : ''}</div>`;
    }
    if (docsPgm.length) {
      const MAX = 6; const altos = docsPgm.filter((d) => d.pgm.n === 'alta').length;
      const motivosDoc = (d) => d.pgm.m.map((m) => m.fonte === 'texto'
        ? `<div class="dm">${esc(m.motivo)} <span class="termo">— no texto:</span><blockquote class="trecho">${destacarTermo(m.trecho, m.termo)}</blockquote></div>`
        : `<div class="dm">${esc(m.motivo)} <span class="termo">— no título: “${esc(m.termo)}”</span></div>`).join('');
      h += `<div class="bloco docpgm${altos ? '' : ' m'}"><h4>Documentos de interesse da PGM (${docsPgm.length})</h4><ul class="docs">${docsPgm.slice(0, MAX).map((d) =>
        `<li><span class="tp">${esc(d.tipo)}</span><a href="${esc(d.u)}" target="_blank" rel="noopener">${realcar(d.t, tt)}</a>${seloDocPgm(d.pgm)}${docsNovos.has(d.u) ? '<span class="nv">NOVO</span>' : ''}${motivosDoc(d)}</li>`).join('')}</ul>${docsPgm.length > MAX ? `<div class="ini">… e mais ${docsPgm.length - MAX}, destacados na lista de documentos abaixo.</div>` : ''}</div>`;
    }
    if (p.catalogo) {
      const t = p.tram[0];
      return `${h}${t ? `<div class="meta"><span><b>Último andamento:</b> ${fmtData(t.data)} – ${realcar(t.desc, tt)}</span></div>` : ''}
        <div class="links-cat">${p.docs.map((d) => `<a href="${esc(d.u)}" target="_blank" rel="noopener">${d.tipo === 'Proposição' ? 'Inteiro teor' : 'Documento do último andamento'}</a>`).join(' · ')}${p.docs.length ? ' · ' : ''}<a href="${esc(p.url)}" target="_blank" rel="noopener">Tramitação completa ${C.site}</a></div></article>`;
    }
    h += `<details><summary>Documentos (${p.docs.length}${docsPgm.length ? ` · <span class="sum-pgm">${docsPgm.length} de interesse da PGM</span>` : ''})</summary><ul class="docs">${p.docs.map((d) =>
      `<li${d.pgm ? ` class="doc-pgm ${d.pgm.n}"` : ''}><span class="tp">${esc(d.tipo)}</span><a href="${esc(d.u)}" target="_blank" rel="noopener">${realcar(d.t, tt)}</a>${seloDocPgm(d.pgm)}${docsNovos.has(d.u) ? '<span class="nv">NOVO</span>' : ''}${d.txt === 'vazio' ? '<span class="semtxt" title="Documento digitalizado (imagem): o texto não pôde ser lido automaticamente">sem texto legível</span>' : ''}</li>`).join('') || '<li>Nenhum documento publicado.</li>'}</ul></details>`;
    if (FED) h += `<details><summary>Tramitação (${p.tram.length})</summary><table class="tram"><thead><tr><th>Data</th><th>Órgão</th><th>Andamento</th></tr></thead><tbody>${p.tram.map((t) =>
      `<tr><td>${fmtData(t.data)}</td><td>${esc(t.orgao)}</td><td>${realcar(t.desc, tt)}</td></tr>`).join('')}</tbody></table></details>`;
    else h += `<details><summary>Tramitação (${p.tram.length})</summary><table class="tram"><thead><tr><th>Setor</th><th>Chegada</th><th>Saída</th><th>Situação</th></tr></thead><tbody>${p.tram.map((t) =>
      `<tr><td>${esc(t.setor)}</td><td>${fmtData(t.chegada)}</td><td>${fmtData(t.saida)}</td><td>${esc(t.situacao)}</td></tr>`).join('')}</tbody></table></details>`;
    if (p.vot.length) h += `<details><summary>Votações (${p.vot.length})</summary><table class="tram"><thead><tr><th>Data</th><th>Título</th><th>Sim</th><th>Não</th><th>Abst.</th><th>Resultado</th></tr></thead><tbody>${p.vot.map((v) =>
      `<tr><td>${fmtData(v.data)}</td><td>${esc(v.titulo)}</td><td>${esc(v.sim)}</td><td>${esc(v.nao)}</td><td>${esc(v.abst)}</td><td>${esc(v.resultado)}</td></tr>`).join('')}</tbody></table></details>`;
    return h + '</article>';
  }

  const nAprov = procs.filter((p) => p.cat === 'aprovado').length;
  const nArq = procs.filter((p) => p.cat === 'arquivado').length;
  let ultimoResultado = [];
  function render(manterLimite) {
    if (!manterLimite) st.limite = POR_PAGINA;
    const res = filtrar(); ultimoResultado = res;
    const tt = termos();
    const lista = $('#lista');
    if (!res.length) {
      lista.innerHTML = st.aba === 'seguidos' && !nSeg()
        ? '<div class="vazio">Você ainda não marcou nenhum projeto.<br>Clique na estrela <b>☆</b> ao lado do número de qualquer projeto para acompanhá-lo aqui.</div>'
        : `<div class="vazio">Nenhum projeto encontrado com os filtros atuais.${st.aba === 'alteracoes' ? '<br>Experimente ampliar o período de alterações.' : ''}</div>`;
    } else {
      lista.innerHTML = res.slice(0, st.limite).map((p) => cartao(p, tt)).join('');
    }
    $('#btnMais').hidden = res.length <= st.limite;
    $('#btnMais').textContent = `Mostrar mais (${(res.length - st.limite).toLocaleString('pt-BR')} restantes)`;
    $('#contagem').textContent = `${res.length.toLocaleString('pt-BR')} projeto${res.length === 1 ? '' : 's'}`;
    $('#nSeguidos').textContent = nSeg() ? `(${nSeg()})` : '';
    $('#nAprovados').textContent = `(${nAprov.toLocaleString('pt-BR')})`;
    $('#nArquivados').textContent = `(${nArq.toLocaleString('pt-BR')})`;
    const encAba = st.aba === 'aprovados' || st.aba === 'arquivados';
    $('#lblInativos').hidden = encAba || st.aba === 'seguidos';
    $('#lblAno').hidden = !encAba; $('#lblPeriodo').hidden = encAba; $('#lblAlteracao').hidden = encAba;
    $('#acoesSeguidos').hidden = st.aba !== 'seguidos';
    $('#avisoLista').hidden = st.aba !== 'seguidos' || !seguidos.size;
    const porCasa = { cmpa: 0, cd: 0, sf: 0 }; seguidos.forEach((id) => { porCasa[/^(cd|sf)-/.test(id) ? id.slice(0, 2) : 'cmpa']++; });
    $('#listaPorCasa').innerHTML = 'Você acompanha: ' + Object.keys(porCasa).map((k) => (k === CASA ? `<b>${porCasa[k]} – ${esc(CASAS[k].nome)} (esta aba)</b>` : `<a href="?casa=${k}">${porCasa[k]} – ${esc(CASAS[k].nome)}</a>`)).join(' · ');
    resumoPesquisa(res.length);
    avisoPendente();
    renderKpis();
    salvarFiltros();
  }

  // texto digitado e ainda não pesquisado
  function avisoPendente() {
    const q = F.busca.value.trim(); const pend = q !== st.q && q !== '';
    $('#avisoBusca').hidden = !pend;
    $('#avisoBusca').innerHTML = pend ? 'Clique em <b>Pesquisar</b> ou tecle Enter para fazer a pesquisa.' : '';
  }
  // confirma o que foi pesquisado, onde e quantos projetos foram encontrados
  function resumoPesquisa(n) {
    const el = $('#resumoBusca'); el.hidden = !st.q; if (!st.q) return;
    const onde = { todos: F.inativos.checked ? 'em todos os projetos (em tramitação, aprovados e arquivados)' : 'em todos os projetos em tramitação', aprovados: 'só nos projetos aprovados', arquivados: 'só nos projetos arquivados',
      seguidos: 'só nos projetos que você acompanha', pgm: 'só nos projetos relevantes à PGM', alteracoes: 'só nos projetos com alterações no período' }[st.aba];
    const txt = (s) => s.options[s.selectedIndex].text;
    const filtros = [F.tipo.value && 'espécie: ' + txt(F.tipo), F.relev.value && 'relevância: ' + txt(F.relev), F.tema.value && 'tema: ' + F.tema.value,
      F.alteracao.value && 'alteração: ' + txt(F.alteracao), (st.aba === 'aprovados' || st.aba === 'arquivados') && F.ano.value && 'ano: ' + F.ano.value].filter(Boolean);
    const nomes = { todos: 'todos em tramitação', aprovados: 'aprovados', arquivados: 'arquivados', tudo: 'tudo' };
    const atual = ['pgm', 'alteracoes'].includes(st.aba) ? '' : F.escopo.value;
    el.innerHTML = `<div><b>Pesquisa feita:</b> “${esc(st.q)}” ${onde} – ${esc(C.nome)}${F.integral.checked ? ', inclusive no texto integral' : ''}.
      <b>${n.toLocaleString('pt-BR')} projeto${n === 1 ? '' : 's'} encontrado${n === 1 ? '' : 's'}.</b>${filtros.length ? `<br>Filtros aplicados: ${esc(filtros.join(' · '))}.` : ''}</div>
      <div class="rb-acoes">Pesquisar em: ${Object.keys(nomes).filter((k) => k !== atual).map((k) => `<button type="button" class="btn-link escuro" data-escopo="${k}">${nomes[k]}</button>`).join(' · ')} · <button type="button" class="btn-link escuro" data-limpar>limpar pesquisa</button></div>`;
  }

  function renderKpis() {
    const noP = corte();
    const ativos = procs.filter((p) => p.emTram);
    const alterados = ativos.filter((p) => p.eventos.some(noP)).length;
    const novos = ativos.filter((p) => p.eventos.some((e) => e.tipo === 'novo_processo' && noP(e))).length;
    const docs = eventos.filter((e) => e.tipo === 'novo_documento' && noP(e)).length;
    const alta = ativos.filter((p) => p.relev.nivel === 'alta').length;
    const media = ativos.filter((p) => p.relev.nivel === 'media').length;
    const altaAlt = ativos.filter((p) => ordRelev[p.relev.nivel] >= 2 && p.eventos.some(noP)).length;
    const per = F.periodo.options[F.periodo.selectedIndex].text.toLowerCase();
    const segAlt = procs.filter((p) => segue(p) && p.eventos.some(noP)).length;
    $('#kpis').innerHTML = [
      ['seguidos', nSeg() ? `${segAlt}<small> / ${nSeg()}</small>` : '0', nSeg() ? `acompanhados com alterações (${per})` : 'projetos acompanhados (clique ☆ nos projetos)', 'k-seg'],
      ['todos', ativos.length.toLocaleString('pt-BR'), 'projetos em tramitação', ''],
      ['alterados', alterados.toLocaleString('pt-BR'), `com alterações (${per})`, ''],
      ['novos', novos, `novos projetos (${per})`, ''],
      ['docs', docs.toLocaleString('pt-BR'), `novos documentos${FED ? ' em projetos de interesse da PGM' : ''} (${per})`, ''],
      ['alta', alta, 'relação direta com a PGM', 'k-alta'],
      ['media', media, 'relação indireta com a PGM', 'k-media'],
      ['pgmalt', altaAlt, `de interesse da PGM com alterações`, 'k-alta'],
    ].map(([k, n, r, c]) => `<button type="button" class="kpi ${c}" data-kpi="${k}"><div class="n">${n}</div><div class="r">${r}</div></button>`).join('');
  }

  // ------------------------------------------------------------------ eventos
  function setAba(a) {
    st.aba = a;
    sincronizarEscopo();
    document.querySelectorAll('.abas button').forEach((b) => b.classList.toggle('ativa', b.dataset.aba === a));
    render();
  }
  document.querySelectorAll('.abas button').forEach((b) => b.addEventListener('click', () => setAba(b.dataset.aba)));
  // a pesquisa só é feita no botão Pesquisar (ou Enter) e abrange o escopo escolhido, não a aba em que se está
  function pesquisar() {
    const esc0 = F.escopo.value;
    st.q = F.busca.value.trim();
    F.alteracao.value = '';
    F.inativos.checked = esc0 === 'tudo';
    if (esc0 === 'aprovados' || esc0 === 'arquivados') F.ano.value = '';
    setAba(esc0 === 'tudo' ? 'todos' : esc0);
    if (st.q) $('#resumoBusca').scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  }
  function sincronizarEscopo() {
    F.escopo.value = st.aba === 'todos' && F.inativos.checked ? 'tudo' : ['aprovados', 'arquivados', 'seguidos'].includes(st.aba) ? st.aba : 'todos';
  }
  function limparPesquisa() { F.busca.value = ''; st.q = ''; render(); }
  $('#formBusca').addEventListener('submit', (ev) => { ev.preventDefault(); pesquisar(); });
  F.busca.addEventListener('input', () => { if (!F.busca.value.trim() && st.q) limparPesquisa(); else avisoPendente(); });
  F.escopo.addEventListener('change', () => { if (F.busca.value.trim()) pesquisar(); else { F.inativos.checked = F.escopo.value === 'tudo'; setAba(F.escopo.value === 'tudo' ? 'todos' : F.escopo.value); } });
  F.inativos.addEventListener('change', sincronizarEscopo);
  $('#resumoBusca').addEventListener('click', (ev) => {
    if (ev.target.closest('[data-limpar]')) limparPesquisa();
    const b = ev.target.closest('[data-escopo]'); if (b) { F.escopo.value = b.dataset.escopo; pesquisar(); }
  });
  ['periodo', 'alteracao', 'tipo', 'relev', 'tema', 'ordem', 'inativos', 'ano'].forEach((k) => F[k].addEventListener('change', () => render()));
  F.integral.addEventListener('change', () => { if (F.integral.checked && !TEXTOS) carregarTextos(); else render(); });

  // marcar / desmarcar projeto
  $('#lista').addEventListener('click', (ev) => {
    const b = ev.target.closest('.estrela'); if (!b) return;
    const id = String(b.dataset.seguir);
    if (seguidos.has(id)) seguidos.delete(id); else seguidos.add(id);
    const gravou = salvarSeguidos();
    const p = porId.get(id);
    toast(!gravou ? 'Atenção: este navegador não permite guardar a lista. Use "Copiar link da minha lista" na aba Acompanhando.' : seguidos.has(id) ? `${p ? p.materia : 'Projeto'} adicionado aos acompanhados.` : `${p ? p.materia : 'Projeto'} removido dos acompanhados.`);
    render(true);
  });
  $('#btnLinkSeg').addEventListener('click', async () => {
    if (!seguidos.size) { toast('Marque ao menos um projeto com a estrela antes de copiar o link.'); return; }
    const l = linkSeguidos();
    try { await navigator.clipboard.writeText(l); toast(`Link copiado, com ${seguidos.size} projeto(s) das três casas. Salve nos favoritos ou abra no outro computador.`); }
    catch (e) { prompt('Copie o link abaixo:', l); }
  });
  // cópia de segurança da lista (o navegador guarda a lista localmente; exporte para levar a outro computador)
  $('#btnExpSeg').addEventListener('click', () => {
    const lista = [...seguidos].map((id) => { const p = porId.get(id); return { id, materia: p ? p.materia : '', proc: p ? p.proc : '' }; });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([JSON.stringify({ projetosAcompanhados: lista }, null, 2)], { type: 'application/json' }));
    a.download = 'projetos-acompanhados.json'; document.body.appendChild(a); a.click(); setTimeout(() => a.remove(), 1000);
  });
  $('#btnImpSeg').addEventListener('click', () => $('#arqSeg').click());
  $('#arqSeg').addEventListener('change', async (ev) => {
    const f = ev.target.files[0]; if (!f) return;
    try {
      const j = JSON.parse(await f.text());
      const ids = (j.projetosAcompanhados || j || []).map((x) => String(typeof x === 'object' ? x.id : x));
      let n = 0; ids.forEach((id) => { if (!seguidos.has(id)) { seguidos.add(id); n++; } });
      salvarSeguidos(); toast(`${n} projeto(s) importado(s).`); render();
    } catch (e) { alert('Arquivo inválido: ' + e.message); }
    ev.target.value = '';
  });
  $('#btnMais').addEventListener('click', () => { st.limite += POR_PAGINA; render(true); });
  $('#btnLimpar').addEventListener('click', () => {
    F.busca.value = ''; st.q = ''; F.periodo.value = '7'; F.alteracao.value = ''; F.tipo.value = ''; F.relev.value = ''; F.tema.value = ''; F.ordem.value = 'alteracao'; F.inativos.checked = false; F.ano.value = '';
    render();
  });
  $('#lista').addEventListener('click', (ev) => {
    const b = ev.target.closest('.tema'); if (!b) return;
    F.tema.value = b.dataset.tema; render(); window.scrollTo({ top: 0, behavior: 'smooth' });
  });
  $('#kpis').addEventListener('click', (ev) => {
    const b = ev.target.closest('.kpi'); if (!b) return;
    const k = b.dataset.kpi;
    F.alteracao.value = ''; F.relev.value = '';
    if (k === 'seguidos') return setAba('seguidos');
    if (k === 'todos') return setAba('todos');
    if (k === 'alterados') return setAba('alteracoes');
    if (k === 'novos') { F.alteracao.value = 'novo_processo'; return setAba('alteracoes'); }
    if (k === 'docs') { F.alteracao.value = 'doc'; return setAba('alteracoes'); }
    if (k === 'alta') { F.relev.value = 'alta'; return setAba('pgm'); }
    if (k === 'media') { F.relev.value = 'media'; return setAba('pgm'); }
    if (k === 'pgmalt') { F.relev.value = 'media'; return setAba('alteracoes'); }
  });
  $('#btnAjuda').addEventListener('click', () => $('#dlgAjuda').showModal());

  function descricaoFiltros() {
    const partes = [];
    const nomeAba = { alteracoes: 'Projetos com alterações no período', pgm: 'Projetos relevantes à PGM', todos: 'Todos os projetos em tramitação', seguidos: 'Projetos acompanhados', aprovados: 'Projetos aprovados (com o número da norma)', arquivados: 'Projetos arquivados' }[st.aba];
    partes.push(nomeAba);
    partes.push('Período de alterações: ' + F.periodo.options[F.periodo.selectedIndex].text);
    if (F.alteracao.value) partes.push('Tipo de alteração: ' + F.alteracao.options[F.alteracao.selectedIndex].text);
    if (F.tipo.value) partes.push('Espécie: ' + F.tipo.value);
    if (F.relev.value) partes.push('Relevância PGM: ' + F.relev.options[F.relev.selectedIndex].text);
    if (F.tema.value) partes.push('Tema: ' + F.tema.value);
    if (st.q) partes.push('Pesquisa: ' + st.q + (F.integral.checked ? ' (inclusive no texto integral)' : ''));
    return { titulo: nomeAba, partes };
  }
  function toast(msg) {
    const t = document.createElement('div'); t.className = 'toast'; t.textContent = msg; document.body.appendChild(t);
    setTimeout(() => t.remove(), 3500);
  }
  async function exportar(tipo) {
    if (!ultimoResultado.length) { toast('Nada a exportar com os filtros atuais.'); return; }
    const info = descricaoFiltros();
    const ctx = { processos: ultimoResultado, filtros: info, ultimaColeta: D.ultimaColeta, rotuloRelev: ROTULO_RELEV, classeEvento, fmtData, segue, casaNome: C.nome, casaArq: C.arq };
    const LIM = { docx: 1500, xlsx: 60000 }[tipo];
    if (ctx.processos.length > LIM) {
      if (!confirm(`A lista tem ${ctx.processos.length.toLocaleString('pt-BR')} projetos. ${tipo === 'docx' ? 'O relatório em Word' : 'A planilha'} comporta até ${LIM.toLocaleString('pt-BR')}; serão incluídos os primeiros, na ordem atual.\n\nPara um arquivo menor, use os filtros antes de exportar. Continuar?`)) return;
      ctx.processos = ctx.processos.slice(0, LIM);
    }
    const btn = tipo === 'xlsx' ? $('#btnExcel') : $('#btnWord'); btn.disabled = true;
    try {
      if (tipo === 'xlsx') await window.Exportar.excel(ctx); else await window.Exportar.word(ctx);
      toast(`${tipo === 'xlsx' ? 'Planilha' : 'Relatório'} gerado com ${ctx.processos.length.toLocaleString('pt-BR')} projetos.`);
    } catch (e) { console.error(e); alert('Falha ao gerar o arquivo: ' + e.message); }
    finally { btn.disabled = false; }
  }
  $('#btnExcel').addEventListener('click', () => exportar('xlsx'));
  $('#btnWord').addEventListener('click', () => exportar('docx'));

  // lembra filtros entre visitas
  function salvarFiltros() {
    try { localStorage.setItem('monitorLeg', JSON.stringify({ aba: st.aba, periodo: F.periodo.value, ordem: F.ordem.value })); } catch (e) { /* ignorado */ }
  }
  try {
    const s = JSON.parse(localStorage.getItem('monitorLeg') || '{}');
    if (s.periodo) F.periodo.value = s.periodo;
    if (s.ordem) F.ordem.value = s.ordem;
    if (s.aba) st.aba = s.aba;
  } catch (e) { /* ignorado */ }
  document.querySelectorAll('.abas button').forEach((b) => b.classList.toggle('ativa', b.dataset.aba === st.aba));
  render();

  // página deixada aberta: avisa quando sair uma publicação nova
  if (window.versaoNova) {
    let avisado = false; let ultima = Date.now();
    const conferir = () => {
      if (avisado || Date.now() - ultima < 300000) return; ultima = Date.now();
      window.versaoNova().then((v) => {
        if (!v || avisado) return; avisado = true;
        const b = document.createElement('button'); b.type = 'button'; b.className = 'aviso-versao'; b.textContent = 'Há dados novos. Clique para atualizar.';
        b.addEventListener('click', () => window.abrirVersao(v)); document.body.appendChild(b);
      });
    };
    document.addEventListener('visibilitychange', () => { if (!document.hidden) conferir(); });
    setInterval(conferir, 600000);
  }

  // registro anônimo de acessos (planilha do Google do responsável); uma vez por aba do navegador e casa
  (function registrarAcesso() {
    const url = window.REGISTRO_ACESSOS;
    let id = '';
    try {
      id = localStorage.getItem('monitorLegNavegador') || '';
      if (!/^[A-Z0-9]{8}$/.test(id)) {
        const b = new Uint8Array(5); (window.crypto || window.msCrypto).getRandomValues(b);
        id = Array.from(b, (x) => x.toString(36).toUpperCase().padStart(2, '0')).join('').slice(0, 8).padEnd(8, '0');
        localStorage.setItem('monitorLegNavegador', id);
      }
    } catch (e) { id = 'SEMMEMOR'; }
    const el = document.getElementById('codigoNavegador');
    if (el && url) el.textContent = ` Código deste navegador: ${id}.`;
    if (!url || !window.fetch) return;
    try { if (sessionStorage.getItem('monitorLegRegistrado-' + CASA)) return; sessionStorage.setItem('monitorLegRegistrado-' + CASA, '1'); } catch (e) { /* ignorado */ }
    const ua = navigator.userAgent || '';
    const sistema = /Windows/.test(ua) ? 'Windows' : /Android/.test(ua) ? 'Android' : /iPhone|iPad|iPod/.test(ua) ? 'iOS/iPadOS'
      : /Mac OS X/.test(ua) ? 'macOS' : /CrOS/.test(ua) ? 'ChromeOS' : /Linux/.test(ua) ? 'Linux' : 'outro';
    const navegador = /Edg\//.test(ua) ? 'Edge' : /OPR\/|Opera/.test(ua) ? 'Opera' : /Firefox\//.test(ua) ? 'Firefox'
      : /SamsungBrowser/.test(ua) ? 'Samsung Internet' : /Chrome\//.test(ua) ? 'Chrome' : /Safari\//.test(ua) ? 'Safari' : 'outro';
    const tipo = /iPad|Tablet/.test(ua) ? 'tablet' : /Mobi|iPhone|Android/.test(ua) ? 'celular' : 'computador';
    const dados = {
      dispositivo: id, casa: C.nome, sistema, navegador, tipo,
      tela: `${screen.width}x${screen.height}`, versao: window.VERSAO || '',
      origem: location.protocol === 'file:' ? 'cópia local' : 'online', idioma: navigator.language || ''
    };
    // text/plain e no-cors: o Google aceita sem consulta prévia; a resposta não é lida
    fetch(url, { method: 'POST', mode: 'no-cors', keepalive: true, headers: { 'Content-Type': 'text/plain;charset=utf-8' }, body: JSON.stringify(dados) }).catch(() => {});
  })();

  // palavras-chave oficiais (indexação) do catálogo: arquivo à parte, para a página abrir mais rápido
  if (CAT) setTimeout(() => {
    const s = document.createElement('script'); s.src = `catalogo-${CASA}-indexacao.js${SUFIXO}`;
    s.onload = () => {
      const X = window.CATALOGO_INDEXACAO || {};
      procs.forEach((p) => {
        const k = p.catalogo && X[p.id.slice(CASA.length + 1)]; if (!k) return;
        p.indexacao = k;
        const antes = Object.getOwnPropertyDescriptor(p, 'busca');
        if ('value' in antes) p.busca += ' | ' + norm(k);
      });
      window.CATALOGO_INDEXACAO = null;
      if (termos().length) render(true);
    };
    document.head.appendChild(s);
  }, 300);
})();
