-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r05 PESQUISA COM CLIENTES BAND
-- Rodar no SQL Editor do Supabase do merch, inteiro, DEPOIS do r04.
-- Pode rodar de novo sem problema.
--
-- O QUE ESTE ARQUIVO FAZ
--   Cria o que o modulo Pesquisa precisa para sair do computador e ir para o
--   app e para o portal:
--     5 tabelas novas na pasta "rtm" (todas fechadas, como as outras):
--       pesquisas                      cada pesquisa publicada (so uma ativa)
--       pesquisa_clientes              os clientes BAND da pesquisa e de quem e
--                                      cada um (qual desenvolvedor)
--       pesquisa_respostas             uma linha por cliente respondido
--       pesquisa_respostas_anteriores  o que havia antes de uma correcao
--       pesquisa_acompanhamentos       o que cada resposta ruim abriu, para
--                                      quem, com prazo, situacao e historico
--     7 funcoes novas:
--       do app (desenvolvedor)  minha_pesquisa, gravar_pesquisas
--       do portal (coordenador) pesquisa_publicar, pesquisa_ajustar, pesquisas,
--                               pesquisa_dados, acompanhamento_salvar
--
-- O QUE ESTE ARQUIVO NAO FAZ
--   Nao muda nenhuma tabela nem funcao que ja existe: roteiro, visitas,
--   mensagens e desenvolvedores ficam como estao. Nao toca em nada do merch
--   (pasta "public") nem da auditoria.
--
-- AUTOTESTE
--   Antes de terminar, o arquivo faz um ensaio com 2 clientes de mentira:
--   publica, o desenvolvedor recebe e responde, corrige, o coordenador le e
--   trata um acompanhamento. O ensaio e desfeito logo em seguida: nao sobra
--   nenhuma linha dele. Se alguma etapa do ensaio falhar, o arquivo para com
--   "PARE AQUI" e NADA e alterado.
--
-- DEPOIS DE RODAR
--   O Band Auditoria manda um aviso "Banco rtm: mudou de r04 para r05". E
--   esperado.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.app_meta') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r04', 'r05')) then
    raise exception 'PARE AQUI: rode o r01, o r02, o r03 e o r04 antes deste arquivo. Nada foi alterado.';
  end if;
end $$;

begin;

-- ============================================================================
-- 1. TABELAS
-- ============================================================================

-- Cada pesquisa publicada no portal. So uma fica ativa por vez.
-- A "versao" que o app recebe e o id + a revisao (PQ20261123-101500.3):
-- mudou a distribuicao ou entrou cliente novo, a revisao sobe e o app baixa
-- a lista de novo.
create table if not exists rtm.pesquisas (
  id            text primary key check (id ~ '^[A-Za-z0-9_-]{3,40}$'),
  nome          text not null check (btrim(nome) <> ''),
  escopo        text,                 -- "GC. G3 / SV.G3.1", so para ler
  base_versao   text,                 -- de qual base os clientes vieram
  revisao       integer not null default 1,
  status        text not null default 'ativa' check (status in ('ativa', 'encerrada')),
  criada_em     timestamptz not null default now(),
  criada_por    uuid references rtm.coordenadores(id),
  atualizada_em timestamptz not null default now(),
  encerrada_em  timestamptz
);
create unique index if not exists pesquisas_uma_ativa on rtm.pesquisas (status) where status = 'ativa';

-- Os clientes BAND de cada pesquisa. O cliente BAND e achado pelo CODIGO
-- (a base de clientes nao traz o CNPJ). desenvolvedor_id vazio = cliente
-- ainda sem desenvolvedor.
create table if not exists rtm.pesquisa_clientes (
  pesquisa_id      text not null references rtm.pesquisas(id) on delete cascade,
  cod              text not null check (cod ~ '^[0-9A-Za-z._-]{1,20}$'),
  nome             text,
  lat              double precision,
  lon              double precision,
  rota             text,
  bairro           text,
  cidade           text,
  segmento         text,
  consultor        text,
  sv               text,
  gc               text,
  desenvolvedor_id uuid references rtm.desenvolvedores(id),
  primary key (pesquisa_id, cod)
);
create index if not exists pesquisa_clientes_dev on rtm.pesquisa_clientes (pesquisa_id, desenvolvedor_id);

-- Uma linha por cliente respondido. Voltar ao cliente ou corrigir regrava a
-- linha; o que havia antes vai para pesquisa_respostas_anteriores.
-- "respostas" guarda as perguntas e as respostas como o app mandou.
create table if not exists rtm.pesquisa_respostas (
  id               bigint generated always as identity primary key,
  pesquisa_id      text not null,
  cod              text not null,
  desenvolvedor_id uuid not null references rtm.desenvolvedores(id),
  situacao         text not null,     -- falou, fechado, ausente, novo_dono...
  respostas        jsonb not null default '{}'::jsonb,
  data             date,
  hora             time,
  quando           timestamptz,
  duracao_seg      integer,
  tentativas       smallint,
  gps_lat          double precision,
  gps_lon          double precision,
  gps_acc          double precision,
  dist_m           integer,           -- do GPS do celular ate o cliente, em metros
  recebido_em      timestamptz not null default now(),
  unique (pesquisa_id, cod),
  foreign key (pesquisa_id, cod) references rtm.pesquisa_clientes (pesquisa_id, cod) on delete cascade
);
create index if not exists pesquisa_respostas_recebido on rtm.pesquisa_respostas (pesquisa_id, recebido_em);

create table if not exists rtm.pesquisa_respostas_anteriores (
  id          bigint generated always as identity primary key,
  resposta_id bigint not null,
  guardado_em timestamptz not null default now(),
  linha       jsonb not null
);
create index if not exists pesquisa_respostas_anteriores_resp on rtm.pesquisa_respostas_anteriores (resposta_id);

-- O que cada resposta ruim abriu. Um por cliente e por regra (cancelar,
-- entrega, retorno...). O historico guarda cada mudanca: quando, quem, para
-- qual situacao e a anotacao.
create table if not exists rtm.pesquisa_acompanhamentos (
  id               bigint generated always as identity primary key,
  pesquisa_id      text not null,
  cod              text not null,
  regra            text not null check (regra ~ '^[a-z0-9_]{1,40}$'),
  nivel            text not null default 'normal'
                     check (nivel in ('urgente', 'alto', 'normal', 'oportunidade')),
  titulo           text not null,
  para             text,              -- quem trata: Supervisor, Gerente, Logistica...
  prazo            date,
  status           text not null default 'aberto'
                     check (status in ('aberto', 'tratando', 'resolvido', 'cancelado')),
  nota             text,              -- o que foi feito
  historico        jsonb not null default '[]'::jsonb,
  desenvolvedor_id uuid references rtm.desenvolvedores(id),
  aberto_em        timestamptz not null default now(),
  atualizado_em    timestamptz not null default now(),
  resolvido_em     timestamptz,
  unique (pesquisa_id, cod, regra),
  foreign key (pesquisa_id, cod) references rtm.pesquisa_clientes (pesquisa_id, cod) on delete cascade
);
create index if not exists pesquisa_acomp_atualizado on rtm.pesquisa_acompanhamentos (pesquisa_id, atualizado_em);

-- Nascem fechadas, como as outras: so as funcoes abaixo leem e gravam.
alter table rtm.pesquisas                     enable row level security;
alter table rtm.pesquisa_clientes             enable row level security;
alter table rtm.pesquisa_respostas            enable row level security;
alter table rtm.pesquisa_respostas_anteriores enable row level security;
alter table rtm.pesquisa_acompanhamentos      enable row level security;

-- ============================================================================
-- 2. AJUDANTES (internos, ninguem de fora chama)
-- ============================================================================

-- uma resposta no formato que o app e o portal usam
create or replace function rtm._pesquisa_resposta_json(r rtm.pesquisa_respostas, p_login text default null)
returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'cod', r.cod, 'pesquisa', r.pesquisa_id, 'situacao', r.situacao, 'r', r.respostas,
    'data', coalesce(to_char(r.data, 'DD/MM/YYYY'), ''),
    'hora', coalesce(to_char(r.hora, 'HH24:MI'), ''),
    'quando', coalesce(to_char(r.quando at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'), ''),
    'duracao_seg', r.duracao_seg, 'tentativas', r.tentativas,
    'gps_lat', r.gps_lat, 'gps_lon', r.gps_lon, 'gps_acc', r.gps_acc, 'dist', r.dist_m,
    'devLogin', p_login,
    'recebidoEm', to_char(r.recebido_em at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'))
$$;

-- um acompanhamento no formato do portal
create or replace function rtm._pesquisa_acomp_json(a rtm.pesquisa_acompanhamentos) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'id', a.id, 'cod', a.cod, 'regra', a.regra, 'nivel', a.nivel, 'titulo', a.titulo,
    'para', coalesce(a.para, ''), 'prazo', coalesce(to_char(a.prazo, 'YYYY-MM-DD'), ''),
    'status', a.status, 'nota', coalesce(a.nota, ''), 'historico', a.historico,
    'devLogin', (select d.login from rtm.desenvolvedores d where d.id = a.desenvolvedor_id),
    'abertoEm', a.aberto_em, 'atualizadoEm', a.atualizado_em, 'resolvidoEm', a.resolvido_em)
$$;

-- Confere a lista de clientes que o portal mandou (publicar ou acrescentar).
-- Qualquer problema para tudo, com a explicacao.
create or replace function rtm._pesquisa_confere_clientes(p_clientes jsonb) returns void
language plpgsql stable set search_path = '' as $$
declare v_falta text;
begin
  if p_clientes is null or jsonb_typeof(p_clientes) <> 'array' or jsonb_array_length(p_clientes) = 0 then
    raise exception 'Pesquisa sem clientes. Nada foi gravado.';
  end if;
  if jsonb_array_length(p_clientes) > 8000 then
    raise exception 'Mande no maximo 8000 clientes por vez (vieram %). Nada foi gravado.',
      jsonb_array_length(p_clientes);
  end if;

  select string_agg(coalesce(nullif(btrim(c ->> 'cod'), ''), '(vazio)'), ', ') into v_falta
    from (select c from jsonb_array_elements(p_clientes) c
           where coalesce(btrim(c ->> 'cod'), '') !~ '^[0-9A-Za-z._-]{1,20}$' limit 5) x;
  if v_falta is not null then
    raise exception 'Cliente com codigo invalido (primeiros: %). Nada foi gravado.', v_falta;
  end if;

  select string_agg(cod, ', ') into v_falta
    from (select btrim(c ->> 'cod') as cod from jsonb_array_elements(p_clientes) c
           group by 1 having count(*) > 1 limit 5) x;
  if v_falta is not null then
    raise exception 'Cliente repetido na lista (primeiros: %). Nada foi gravado.', v_falta;
  end if;

  select string_agg(l, ', ') into v_falta
    from (select distinct lower(btrim(c ->> 'dev')) as l from jsonb_array_elements(p_clientes) c
           where coalesce(btrim(c ->> 'dev'), '') <> '') x
   where not exists (select 1 from rtm.desenvolvedores d where d.login = x.l and d.ativo);
  if v_falta is not null then
    raise exception 'Desenvolvedor % nao encontrado ou desativado. Nada foi gravado.', v_falta;
  end if;
end $$;

-- ============================================================================
-- 3. APP DO DESENVOLVEDOR
-- ============================================================================

-- A pesquisa ativa, so com os clientes deste desenvolvedor.
--   sem pesquisa ativa, ou sem cliente para ele -> nulo (o modulo some do app)
--   o app ja tem esta versao                   -> { versao, igual: true }
--   senao -> a lista e o que ja foi respondido nesses clientes (para o app
--            nao mostrar como "a fazer" depois de trocar de celular)
create or replace function rtm.minha_pesquisa(p_versao text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  p rtm.pesquisas;
  v_versao text;
begin
  select * into p from rtm.pesquisas where status = 'ativa';
  if p.id is null then return null; end if;
  if not exists (select 1 from rtm.pesquisa_clientes c
                  where c.pesquisa_id = p.id and c.desenvolvedor_id = v_dev) then
    return null;
  end if;
  v_versao := p.id || '.' || p.revisao;
  if p_versao is not null and p_versao = v_versao then
    return jsonb_build_object('ok', true, 'id', p.id, 'versao', v_versao, 'igual', true);
  end if;
  return jsonb_build_object('ok', true, 'id', p.id, 'versao', v_versao, 'nome', p.nome,
    'clientes', (
      select jsonb_agg(jsonb_build_object(
               'cod', c.cod, 'nome', coalesce(c.nome, ''), 'lat', c.lat, 'lon', c.lon,
               'rota', coalesce(c.rota, ''), 'bairro', coalesce(c.bairro, ''),
               'cidade', coalesce(c.cidade, ''), 'seg', coalesce(c.segmento, ''),
               'consultor', coalesce(c.consultor, '')) order by c.rota, c.nome, c.cod)
        from rtm.pesquisa_clientes c
       where c.pesquisa_id = p.id and c.desenvolvedor_id = v_dev),
    'respostas', coalesce((
      select jsonb_agg(rtm._pesquisa_resposta_json(r, null) order by r.recebido_em)
        from rtm.pesquisa_respostas r
        join rtm.pesquisa_clientes c on c.pesquisa_id = r.pesquisa_id and c.cod = r.cod
       where r.pesquisa_id = p.id and c.desenvolvedor_id = v_dev), '[]'::jsonb));
end $$;

-- Recebe as pesquisas respondidas no app. Uma linha por cliente: voltar ao
-- cliente ou corrigir regrava a linha (a anterior fica guardada).
-- Os acompanhamentos vem prontos do app, em "acomp". O que a resposta nova
-- deixou de pedir e ninguem comecou a tratar e cancelado; "voltar ao cliente"
-- vira resolvido quando o desenvolvedor volta.
-- Nada e recusado em silencio: o que nao entrou volta em "recusadas".
create or replace function rtm.gravar_pesquisas(p_respostas jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  v jsonb;
  a jsonb;
  v_cod text;
  v_pid text;
  v_sit text;
  v_r jsonb;
  v_ant rtm.pesquisa_respostas;
  v_data date;
  v_regra text;
  v_regras text[];
  n_novas int := 0;
  n_atual int := 0;
  n_ac int := 0;
  recusadas jsonb := '[]'::jsonb;
begin
  if p_respostas is null or jsonb_typeof(p_respostas) <> 'array' then
    raise exception 'Envio sem a lista de pesquisas.';
  end if;
  if jsonb_array_length(p_respostas) > 200 then
    raise exception 'Mande no maximo 200 pesquisas por envio (vieram %).', jsonb_array_length(p_respostas);
  end if;

  for v in select * from jsonb_array_elements(p_respostas) loop
    v_cod := rtm._t(v, 'cod');
    if v_cod is null then
      recusadas := recusadas || jsonb_build_object('cod', '', 'motivo', 'sem o codigo do cliente');
      continue;
    end if;

    -- de qual pesquisa: a que o app informou; sem isso, a ativa
    v_pid := coalesce(rtm._t(v, 'pesquisa'),
                      nullif(regexp_replace(coalesce(rtm._t(v, 'versao'), ''), '\.[0-9]+$', ''), ''));
    if v_pid is null or not exists (select 1 from rtm.pesquisas where id = v_pid) then
      v_pid := null;
      select id into v_pid from rtm.pesquisas where status = 'ativa';
    end if;
    if v_pid is null or not exists (select 1 from rtm.pesquisa_clientes c
                                     where c.pesquisa_id = v_pid and c.cod = v_cod) then
      recusadas := recusadas || jsonb_build_object('cod', v_cod, 'motivo', 'cliente fora da pesquisa');
      continue;
    end if;

    v_sit := rtm._t(v, 'situacao');
    v_r := v -> 'r';
    if v_sit is null or v_sit !~ '^[a-z0-9_]{1,30}$' or v_r is null or jsonb_typeof(v_r) <> 'object' then
      recusadas := recusadas || jsonb_build_object('cod', v_cod,
                                  'motivo', 'pesquisa sem a situacao ou sem as respostas');
      continue;
    end if;
    if length(v_r::text) > 20000 then
      recusadas := recusadas || jsonb_build_object('cod', v_cod, 'motivo', 'respostas grandes demais');
      continue;
    end if;

    -- guarda o que havia antes, se o conteudo mudou
    v_ant := null;
    select * into v_ant from rtm.pesquisa_respostas where pesquisa_id = v_pid and cod = v_cod;
    if v_ant.id is not null
       and (v_ant.respostas is distinct from v_r or v_ant.situacao is distinct from v_sit) then
      insert into rtm.pesquisa_respostas_anteriores (resposta_id, linha) values (v_ant.id, to_jsonb(v_ant));
    end if;

    v_data := coalesce(rtm._data(v ->> 'data'), (now() at time zone 'America/Sao_Paulo')::date);

    insert into rtm.pesquisa_respostas as t (
      pesquisa_id, cod, desenvolvedor_id, situacao, respostas, data, hora, quando,
      duracao_seg, tentativas, gps_lat, gps_lon, gps_acc, dist_m, recebido_em)
    values (
      v_pid, v_cod, v_dev, v_sit, v_r, v_data, rtm._hora(v ->> 'hora'), rtm._momento(v ->> 'quando'),
      -- sem o numero fica vazio (e nao zero): "greatest" sozinho trocaria vazio por 0
      case when rtm._n(v ->> 'duracao_seg') is not null
           then least(greatest(round(rtm._n(v ->> 'duracao_seg')), 0), 864000)::integer end,
      least(greatest(coalesce(round(rtm._n(v ->> 'tentativas')), 1), 1), 999)::smallint,
      rtm._n(v ->> 'gps_lat'), rtm._n(v ->> 'gps_lon'), rtm._n(v ->> 'gps_acc'),
      case when rtm._n(v ->> 'dist') is not null
           then least(greatest(round(rtm._n(v ->> 'dist')), 0), 100000000)::integer end,
      now())
    on conflict (pesquisa_id, cod) do update set
      desenvolvedor_id = excluded.desenvolvedor_id,
      situacao = excluded.situacao,
      respostas = excluded.respostas,
      data = excluded.data,
      hora = coalesce(excluded.hora, t.hora),
      quando = coalesce(excluded.quando, t.quando),
      duracao_seg = coalesce(excluded.duracao_seg, t.duracao_seg),
      tentativas = greatest(coalesce(excluded.tentativas, 1), coalesce(t.tentativas, 1)),
      gps_lat = coalesce(excluded.gps_lat, t.gps_lat),
      gps_lon = coalesce(excluded.gps_lon, t.gps_lon),
      gps_acc = coalesce(excluded.gps_acc, t.gps_acc),
      dist_m = coalesce(excluded.dist_m, t.dist_m),
      recebido_em = now();

    if v_ant.id is null then n_novas := n_novas + 1; else n_atual := n_atual + 1; end if;

    -- acompanhamentos que esta resposta pede
    v_regras := array[]::text[];
    if jsonb_typeof(v -> 'acomp') = 'array' then
      for a in select * from jsonb_array_elements(v -> 'acomp') loop
        v_regra := rtm._t(a, 'id');
        if v_regra is null or v_regra !~ '^[a-z0-9_]{1,40}$' or rtm._t(a, 't') is null then
          continue;
        end if;
        v_regras := v_regras || v_regra;
        insert into rtm.pesquisa_acompanhamentos as k (
          pesquisa_id, cod, regra, nivel, titulo, para, prazo, desenvolvedor_id, historico)
        values (
          v_pid, v_cod, v_regra,
          case when rtm._t(a, 'n') in ('urgente', 'alto', 'normal', 'oportunidade')
               then rtm._t(a, 'n') else 'normal' end,
          left(rtm._t(a, 't'), 200), left(rtm._t(a, 'para'), 60),
          v_data + least(greatest(coalesce(round(rtm._n(a ->> 'dias')), 7), 0), 120)::integer,
          v_dev,
          jsonb_build_array(jsonb_build_object('em', now(), 'por', 'app', 'status', 'aberto')))
        on conflict (pesquisa_id, cod, regra) do update set
          nivel = excluded.nivel,
          titulo = excluded.titulo,
          -- tinha sido cancelado e a resposta voltou a pedir: reabre
          status = case when k.status = 'cancelado' then 'aberto' else k.status end,
          prazo = case when k.status = 'cancelado' then excluded.prazo else k.prazo end,
          historico = case when k.status = 'cancelado'
                           then k.historico || jsonb_build_object('em', now(), 'por', 'app',
                                  'status', 'aberto', 'nota', 'Reaberto: a resposta voltou a pedir')
                           else k.historico end,
          atualizado_em = case when k.status = 'cancelado'
                                 or k.titulo is distinct from excluded.titulo
                                 or k.nivel is distinct from excluded.nivel
                               then now() else k.atualizado_em end;
        n_ac := n_ac + 1;
      end loop;
    end if;

    -- o que a resposta nova deixou de pedir
    update rtm.pesquisa_acompanhamentos k set
      status = case when k.regra = 'retorno' then 'resolvido' else 'cancelado' end,
      resolvido_em = case when k.regra = 'retorno' then now() else k.resolvido_em end,
      historico = k.historico || jsonb_build_object('em', now(), 'por', 'app',
                    'status', case when k.regra = 'retorno' then 'resolvido' else 'cancelado' end,
                    'nota', case when k.regra = 'retorno' then 'O desenvolvedor voltou ao cliente'
                                 else 'A resposta foi corrigida no app' end),
      atualizado_em = now()
    where k.pesquisa_id = v_pid and k.cod = v_cod
      and not (k.regra = any (v_regras))
      and (k.status = 'aberto' or (k.regra = 'retorno' and k.status = 'tratando'));
  end loop;

  return jsonb_build_object('ok', true, 'gravadas', n_novas, 'atualizadas', n_atual,
                            'acompanhamentos', n_ac, 'recusadas', recusadas);
end $$;

-- ============================================================================
-- 4. PORTAL DO COORDENADOR
-- ============================================================================

-- Publica uma pesquisa nova, tudo ou nada. A que estava ativa e encerrada
-- (as respostas dela ficam guardadas).
--   { nome, escopo, baseVersao,
--     clientes: [ {cod, nome, lat, lon, rota, bairro, cidade, seg, consultor,
--                  sv, gc, dev} ] }      dev = login (dc1) ou vazio
create or replace function rtm.pesquisa_publicar(p_pesquisa jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  v_id text;
  n int;
begin
  if rtm._t(p_pesquisa, 'nome') is null then
    raise exception 'Pesquisa sem nome. Nada foi publicado.';
  end if;
  perform rtm._pesquisa_confere_clientes(p_pesquisa -> 'clientes');

  v_id := 'PQ' || to_char(now() at time zone 'America/Sao_Paulo', 'YYYYMMDD-HH24MISS');
  if exists (select 1 from rtm.pesquisas where id = v_id) then
    raise exception 'Ja existe uma pesquisa publicada neste mesmo segundo. Tente de novo.';
  end if;

  update rtm.pesquisas set status = 'encerrada', encerrada_em = now(), atualizada_em = now()
   where status = 'ativa';
  insert into rtm.pesquisas (id, nome, escopo, base_versao, criada_por)
  values (v_id, left(rtm._t(p_pesquisa, 'nome'), 120), left(rtm._t(p_pesquisa, 'escopo'), 300),
          left(rtm._t(p_pesquisa, 'baseVersao'), 60), v_coord);

  insert into rtm.pesquisa_clientes (pesquisa_id, cod, nome, lat, lon, rota, bairro, cidade,
                                     segmento, consultor, sv, gc, desenvolvedor_id)
  select v_id, btrim(c ->> 'cod'), rtm._t(c, 'nome'), rtm._n(c ->> 'lat'), rtm._n(c ->> 'lon'),
         rtm._t(c, 'rota'), rtm._t(c, 'bairro'), rtm._t(c, 'cidade'), rtm._t(c, 'seg'),
         rtm._t(c, 'consultor'), rtm._t(c, 'sv'), rtm._t(c, 'gc'),
         (select d.id from rtm.desenvolvedores d where d.login = lower(btrim(c ->> 'dev')))
    from jsonb_array_elements(p_pesquisa -> 'clientes') c;
  get diagnostics n = row_count;

  return jsonb_build_object('ok', true, 'id', v_id, 'versao', v_id || '.1', 'clientes', n);
end $$;

-- Ajusta uma pesquisa que ja existe. Cada chave e opcional:
--   nome      : texto novo
--   status    : 'encerrada' ou 'ativa' (reativar encerra a que estiver ativa)
--   rotas     : { "311": "dc1", "312": "" }  troca o desenvolvedor da rota
--               inteira (vazio = tira de todo mundo)
--   clientes  : [ ... ]  acrescenta clientes (ou atualiza os que ja estao)
-- Qualquer ajuste sobe a revisao, e os apps baixam a lista de novo.
create or replace function rtm.pesquisa_ajustar(p_id text, p_mudanca jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  p rtm.pesquisas;
  k text;
  v_login text;
  v_dev uuid;
  v_status text := rtm._t(p_mudanca, 'status');
  n int;
  n_dist int := 0;
  n_cli int := 0;
begin
  perform rtm._exige_coord();
  select * into p from rtm.pesquisas where id = p_id for update;
  if p.id is null then raise exception 'Pesquisa % nao encontrada.', p_id; end if;

  if rtm._t(p_mudanca, 'nome') is not null then
    update rtm.pesquisas set nome = left(rtm._t(p_mudanca, 'nome'), 120) where id = p_id;
  end if;

  if v_status = 'encerrada' then
    update rtm.pesquisas set status = 'encerrada', encerrada_em = now() where id = p_id;
  elsif v_status = 'ativa' then
    update rtm.pesquisas set status = 'encerrada', encerrada_em = now(), atualizada_em = now()
     where status = 'ativa' and id <> p_id;
    update rtm.pesquisas set status = 'ativa', encerrada_em = null where id = p_id;
  elsif v_status is not null then
    raise exception 'Situacao % desconhecida. Nada foi alterado.', v_status;
  end if;

  if jsonb_typeof(p_mudanca -> 'rotas') = 'object' then
    for k, v_login in select key, lower(btrim(value)) from jsonb_each_text(p_mudanca -> 'rotas') loop
      v_dev := null;
      if coalesce(v_login, '') <> '' then
        select id into v_dev from rtm.desenvolvedores where login = v_login and ativo;
        if v_dev is null then
          raise exception 'Desenvolvedor % nao encontrado ou desativado. Nada foi alterado.', v_login;
        end if;
      end if;
      update rtm.pesquisa_clientes set desenvolvedor_id = v_dev
       where pesquisa_id = p_id and coalesce(rota, '') = k and desenvolvedor_id is distinct from v_dev;
      get diagnostics n = row_count;
      n_dist := n_dist + n;
    end loop;
  end if;

  if p_mudanca ? 'clientes' then
    perform rtm._pesquisa_confere_clientes(p_mudanca -> 'clientes');
    insert into rtm.pesquisa_clientes as t (pesquisa_id, cod, nome, lat, lon, rota, bairro, cidade,
                                            segmento, consultor, sv, gc, desenvolvedor_id)
    select p_id, btrim(c ->> 'cod'), rtm._t(c, 'nome'), rtm._n(c ->> 'lat'), rtm._n(c ->> 'lon'),
           rtm._t(c, 'rota'), rtm._t(c, 'bairro'), rtm._t(c, 'cidade'), rtm._t(c, 'seg'),
           rtm._t(c, 'consultor'), rtm._t(c, 'sv'), rtm._t(c, 'gc'),
           (select d.id from rtm.desenvolvedores d where d.login = lower(btrim(c ->> 'dev')))
      from jsonb_array_elements(p_mudanca -> 'clientes') c
    on conflict (pesquisa_id, cod) do update set
      nome = excluded.nome, lat = excluded.lat, lon = excluded.lon, rota = excluded.rota,
      bairro = excluded.bairro, cidade = excluded.cidade, segmento = excluded.segmento,
      consultor = excluded.consultor, sv = excluded.sv, gc = excluded.gc,
      desenvolvedor_id = excluded.desenvolvedor_id;
    get diagnostics n_cli = row_count;
  end if;

  update rtm.pesquisas set revisao = revisao + 1, atualizada_em = now() where id = p_id
  returning * into p;
  return jsonb_build_object('ok', true, 'id', p.id, 'versao', p.id || '.' || p.revisao,
                            'status', p.status, 'redistribuidos', n_dist, 'clientes', n_cli);
end $$;

-- As pesquisas, da mais nova para a mais antiga, com os numeros de cada uma.
create or replace function rtm.pesquisas() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform rtm._exige_coord();
  return jsonb_build_object('ok', true, 'pesquisas', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', p.id, 'versao', p.id || '.' || p.revisao, 'nome', p.nome,
             'escopo', coalesce(p.escopo, ''), 'baseVersao', coalesce(p.base_versao, ''),
             'status', p.status, 'criadaEm', p.criada_em, 'encerradaEm', p.encerrada_em,
             'clientes', (select count(*) from rtm.pesquisa_clientes c where c.pesquisa_id = p.id),
             'respostas', (select count(*) from rtm.pesquisa_respostas r where r.pesquisa_id = p.id),
             'acompanhamentos', (select count(*) from rtm.pesquisa_acompanhamentos a
                                  where a.pesquisa_id = p.id and a.status in ('aberto', 'tratando')))
             order by p.criada_em desc)
      from rtm.pesquisas p), '[]'::jsonb));
end $$;

-- Tudo de uma pesquisa para o portal. Sem p_id = a ativa (ou a mais nova).
--   clientes        : so vem se o portal ainda nao tem esta versao (p_versao)
--   respostas e
--   acompanhamentos : sem p_desde vem tudo; com p_desde, so o que chegou ou
--                     mudou depois (com 2 minutos de folga, para nao perder
--                     nada que estava sendo gravado na hora). O portal junta
--                     pelo codigo do cliente e pelo id do acompanhamento.
create or replace function rtm.pesquisa_dados(p_id text default null, p_versao text default null,
                                              p_desde timestamptz default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  p rtm.pesquisas;
  v_versao text;
  v_corte timestamptz := p_desde - interval '2 minutes';
  saida jsonb;
begin
  perform rtm._exige_coord();
  if p_id is null then
    select * into p from rtm.pesquisas order by (status = 'ativa') desc, criada_em desc limit 1;
  else
    select * into p from rtm.pesquisas where id = p_id;
  end if;
  if p.id is null then return jsonb_build_object('ok', true, 'pesquisa', null); end if;

  v_versao := p.id || '.' || p.revisao;
  saida := jsonb_build_object('ok', true, 'agora', now(),
    'pesquisa', jsonb_build_object('id', p.id, 'versao', v_versao, 'nome', p.nome,
      'escopo', coalesce(p.escopo, ''), 'baseVersao', coalesce(p.base_versao, ''),
      'status', p.status, 'criadaEm', p.criada_em, 'encerradaEm', p.encerrada_em));

  if p_versao is distinct from v_versao then
    saida := saida || jsonb_build_object('clientes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cod', c.cod, 'nome', coalesce(c.nome, ''), 'lat', c.lat, 'lon', c.lon,
               'rota', coalesce(c.rota, ''), 'bairro', coalesce(c.bairro, ''),
               'cidade', coalesce(c.cidade, ''), 'seg', coalesce(c.segmento, ''),
               'consultor', coalesce(c.consultor, ''), 'sv', coalesce(c.sv, ''),
               'gc', coalesce(c.gc, ''), 'dev', coalesce(d.login, ''))
               order by c.rota, c.nome, c.cod)
        from rtm.pesquisa_clientes c
        left join rtm.desenvolvedores d on d.id = c.desenvolvedor_id
       where c.pesquisa_id = p.id), '[]'::jsonb));
  end if;

  saida := saida || jsonb_build_object(
    'respostas', coalesce((
      select jsonb_agg(rtm._pesquisa_resposta_json(r, d.login) order by r.recebido_em, r.id)
        from rtm.pesquisa_respostas r
        left join rtm.desenvolvedores d on d.id = r.desenvolvedor_id
       where r.pesquisa_id = p.id and (v_corte is null or r.recebido_em > v_corte)), '[]'::jsonb),
    'acompanhamentos', coalesce((
      select jsonb_agg(rtm._pesquisa_acomp_json(a) order by a.id)
        from rtm.pesquisa_acompanhamentos a
       where a.pesquisa_id = p.id and (v_corte is null or a.atualizado_em > v_corte)), '[]'::jsonb));
  return saida;
end $$;

-- O coordenador trata um acompanhamento. Cada chave e opcional:
--   status : aberto | tratando | resolvido | cancelado
--   nota   : o que foi feito        para : quem trata        prazo : data
-- Cada mudanca entra no historico, com a hora e quem fez.
create or replace function rtm.acompanhamento_salvar(p_id bigint, p_mudanca jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  a rtm.pesquisa_acompanhamentos;
  v_status text;
  v_nota text := left(rtm._t(p_mudanca, 'nota'), 1000);
  v_para text := left(rtm._t(p_mudanca, 'para'), 60);
  v_prazo date;
  v_quem text;
begin
  select * into a from rtm.pesquisa_acompanhamentos where id = p_id for update;
  if a.id is null then raise exception 'Acompanhamento % nao encontrado.', p_id; end if;

  v_status := coalesce(rtm._t(p_mudanca, 'status'), a.status);
  if v_status not in ('aberto', 'tratando', 'resolvido', 'cancelado') then
    raise exception 'Situacao % desconhecida. Nada foi alterado.', v_status;
  end if;
  if rtm._t(p_mudanca, 'prazo') is not null then
    v_prazo := rtm._data(p_mudanca ->> 'prazo');
    if v_prazo is null then
      raise exception 'Prazo invalido (%). Nada foi alterado.', p_mudanca ->> 'prazo';
    end if;
  end if;
  select nome into v_quem from rtm.coordenadores where id = v_coord;

  update rtm.pesquisa_acompanhamentos k set
    status = v_status,
    nota = coalesce(v_nota, k.nota),
    para = coalesce(v_para, k.para),
    prazo = coalesce(v_prazo, k.prazo),
    resolvido_em = case when v_status = 'resolvido' then coalesce(k.resolvido_em, now()) end,
    historico = k.historico || jsonb_strip_nulls(jsonb_build_object(
                  'em', now(), 'por', coalesce(v_quem, 'coordenador'), 'status', v_status,
                  'nota', v_nota, 'para', v_para, 'prazo', to_char(v_prazo, 'YYYY-MM-DD'))),
    atualizado_em = now()
  where k.id = p_id
  returning * into a;

  return jsonb_build_object('ok', true, 'acompanhamento', rtm._pesquisa_acomp_json(a));
end $$;

-- ============================================================================
-- 5. QUEM PODE CHAMAR O QUE
--   As tabelas novas ficam fechadas. Das funcoes novas, so as 7 publicas sao
--   liberadas, e so para quem esta logado; os 3 ajudantes ninguem chama de fora.
-- ============================================================================
revoke all on rtm.pesquisas, rtm.pesquisa_clientes, rtm.pesquisa_respostas,
              rtm.pesquisa_respostas_anteriores, rtm.pesquisa_acompanhamentos
  from public, anon, authenticated;
revoke all on all sequences in schema rtm from public, anon, authenticated;

revoke execute on function
  rtm._pesquisa_resposta_json(rtm.pesquisa_respostas, text),
  rtm._pesquisa_acomp_json(rtm.pesquisa_acompanhamentos),
  rtm._pesquisa_confere_clientes(jsonb),
  rtm.minha_pesquisa(text), rtm.gravar_pesquisas(jsonb),
  rtm.pesquisa_publicar(jsonb), rtm.pesquisa_ajustar(text, jsonb), rtm.pesquisas(),
  rtm.pesquisa_dados(text, text, timestamptz), rtm.acompanhamento_salvar(bigint, jsonb)
from public, anon, authenticated;

grant execute on function
  rtm.minha_pesquisa(text), rtm.gravar_pesquisas(jsonb),
  rtm.pesquisa_publicar(jsonb), rtm.pesquisa_ajustar(text, jsonb), rtm.pesquisas(),
  rtm.pesquisa_dados(text, text, timestamptz), rtm.acompanhamento_salvar(bigint, jsonb)
to authenticated;

-- ============================================================================
-- 6. AUTOTESTE (um ensaio com 2 clientes de mentira, desfeito logo em seguida)
--   O ensaio roda dentro de um bloco que termina sempre com um erro
--   proposital: e esse erro que desfaz tudo o que o ensaio gravou. Se o erro
--   for outro, o arquivo inteiro para e nada e alterado.
-- ============================================================================
do $$
declare
  v_coord_auth uuid;
  v_dev_auth uuid;
  v_dev_login text;
  v_pid text;
  v_ac bigint;
  j jsonb;
  v_res text;
begin
  select auth_id into v_coord_auth from rtm.coordenadores
   where ativo and auth_id is not null order by criado_em limit 1;
  select auth_id, login into v_dev_auth, v_dev_login from rtm.desenvolvedores
   where ativo and auth_id is not null order by ordem limit 1;

  if v_coord_auth is null or v_dev_auth is null then
    v_res := 'NAO RODOU: falta um coordenador ou um desenvolvedor com conta ligada';
  else
    begin
      -- o coordenador publica
      perform set_config('request.jwt.claim.sub', v_coord_auth::text, true);
      j := rtm.pesquisa_publicar(jsonb_build_object('nome', 'AUTOTESTE r05', 'escopo', 'teste',
             'clientes', jsonb_build_array(
               jsonb_build_object('cod', 'T0001', 'nome', 'Cliente de teste 1', 'lat', -16.68,
                                  'lon', -49.26, 'rota', 'T99', 'seg', 'TESTE', 'dev', v_dev_login),
               jsonb_build_object('cod', 'T0002', 'nome', 'Cliente de teste 2', 'lat', -16.69,
                                  'lon', -49.27, 'rota', 'T99', 'seg', 'TESTE', 'dev', v_dev_login))));
      v_pid := j ->> 'id';
      if (j ->> 'clientes')::int <> 2 then raise exception 'publicar: %', j; end if;

      -- o desenvolvedor recebe a lista
      perform set_config('request.jwt.claim.sub', v_dev_auth::text, true);
      j := rtm.minha_pesquisa(null);
      if j is null or jsonb_array_length(j -> 'clientes') <> 2 or (j ->> 'id') <> v_pid then
        raise exception 'minha_pesquisa: %', j;
      end if;
      if (rtm.minha_pesquisa(j ->> 'versao') ->> 'igual') is distinct from 'true' then
        raise exception 'minha_pesquisa nao reconheceu a versao que o app ja tem';
      end if;

      -- responde: um cliente quer cancelar, o outro estava fechado, um codigo nao existe
      j := rtm.gravar_pesquisas(jsonb_build_array(
        jsonb_build_object('cod', 'T0001', 'pesquisa', v_pid, 'situacao', 'falou',
          'r', jsonb_build_object('situacao', 'falou', 'intencao', 'cancelar', 'nps', 3,
                                  'pedido_como', jsonb_build_array('consultor', 'outro'),
                                  'pedido_como_outro', 'teste'),
          'acomp', jsonb_build_array(
            jsonb_build_object('id', 'cancelar', 'n', 'urgente', 'dias', 2, 'para', 'Gerente',
                               't', 'Cliente quer cancelar o cadastro'),
            jsonb_build_object('id', 'detrator', 'n', 'alto', 'dias', 7, 'para', 'Supervisor',
                               't', 'Cliente insatisfeito (nota 3 de recomendacao)')),
          'data', '23/11/2026', 'hora', '10:15', 'quando', '2026-11-23T13:15:00.000Z',
          'duracao_seg', 240, 'tentativas', 1, 'gps_lat', -16.68, 'gps_lon', -49.26,
          'gps_acc', 12.5, 'dist', 35),
        jsonb_build_object('cod', 'T0002', 'versao', v_pid || '.1', 'situacao', 'fechado',
          'r', jsonb_build_object('situacao', 'fechado', 'volta_quando', 'noite'),
          'acomp', jsonb_build_array(
            jsonb_build_object('id', 'retorno', 'n', 'normal', 'dias', 7, 'para', 'Desenvolvedor',
                               't', 'Voltar ao cliente a noite')),
          'data', '23/11/2026', 'hora', '10:40'),
        jsonb_build_object('cod', 'T9999', 'situacao', 'falou', 'r', '{}'::jsonb)));
      if (j ->> 'gravadas')::int <> 2 or jsonb_array_length(j -> 'recusadas') <> 1
         or (j ->> 'acompanhamentos')::int <> 3 then
        raise exception 'gravar_pesquisas (primeiro envio): %', j;
      end if;

      -- corrige: o cliente 1 nao quer mais cancelar; o cliente 2 foi encontrado
      j := rtm.gravar_pesquisas(jsonb_build_array(
        jsonb_build_object('cod', 'T0001', 'pesquisa', v_pid, 'situacao', 'falou',
          'r', jsonb_build_object('situacao', 'falou', 'intencao', 'manter', 'nps', 3),
          'acomp', jsonb_build_array(
            jsonb_build_object('id', 'detrator', 'n', 'alto', 'dias', 7, 'para', 'Supervisor',
                               't', 'Cliente insatisfeito (nota 3 de recomendacao)')),
          'data', '23/11/2026', 'hora', '11:00', 'tentativas', 2),
        jsonb_build_object('cod', 'T0002', 'pesquisa', v_pid, 'situacao', 'falou',
          'r', jsonb_build_object('situacao', 'falou', 'nps', 10),
          'acomp', '[]'::jsonb, 'data', '24/11/2026', 'hora', '19:30', 'tentativas', 2)));
      if (j ->> 'atualizadas')::int <> 2 or (j ->> 'gravadas')::int <> 0 then
        raise exception 'gravar_pesquisas (correcao): %', j;
      end if;
      if (select count(*) from rtm.pesquisa_acompanhamentos
           where pesquisa_id = v_pid and regra = 'cancelar' and status = 'cancelado') <> 1
         or (select count(*) from rtm.pesquisa_acompanhamentos
              where pesquisa_id = v_pid and regra = 'retorno' and status = 'resolvido') <> 1
         or (select count(*) from rtm.pesquisa_acompanhamentos
              where pesquisa_id = v_pid and regra = 'detrator' and status = 'aberto') <> 1 then
        raise exception 'os acompanhamentos nao ficaram como esperado depois da correcao';
      end if;
      if (select count(*) from rtm.pesquisa_respostas_anteriores x
            join rtm.pesquisa_respostas r on r.id = x.resposta_id
           where r.pesquisa_id = v_pid) <> 2 then
        raise exception 'a resposta anterior nao foi guardada na correcao';
      end if;

      -- o desenvolvedor recebe de volta o que ja respondeu (troca de celular)
      j := rtm.minha_pesquisa(null);
      if jsonb_array_length(j -> 'respostas') <> 2 then
        raise exception 'minha_pesquisa nao devolveu as respostas ja enviadas: %', j -> 'respostas';
      end if;

      -- o coordenador le tudo e trata um acompanhamento
      perform set_config('request.jwt.claim.sub', v_coord_auth::text, true);
      j := rtm.pesquisa_dados(v_pid, null, null);
      if jsonb_array_length(j -> 'clientes') <> 2 or jsonb_array_length(j -> 'respostas') <> 2
         or jsonb_array_length(j -> 'acompanhamentos') <> 3 then
        raise exception 'pesquisa_dados: %', j;
      end if;
      j := rtm.pesquisa_dados(null, v_pid || '.1', now());
      if j ? 'clientes' or jsonb_array_length(j -> 'respostas') <> 2 then
        raise exception 'pesquisa_dados (so o que mudou): %', j;
      end if;
      select id into v_ac from rtm.pesquisa_acompanhamentos
       where pesquisa_id = v_pid and regra = 'detrator';
      j := rtm.acompanhamento_salvar(v_ac, jsonb_build_object('status', 'resolvido',
             'nota', 'teste', 'para', 'Gerente', 'prazo', '2026-12-01'));
      if (j -> 'acompanhamento' ->> 'status') <> 'resolvido'
         or (j -> 'acompanhamento' ->> 'prazo') <> '2026-12-01'
         or jsonb_array_length(j -> 'acompanhamento' -> 'historico') <> 2 then
        raise exception 'acompanhamento_salvar: %', j;
      end if;

      -- lista, redistribui a rota (tira do desenvolvedor), acrescenta cliente e encerra
      j := rtm.pesquisas();
      if not exists (select 1 from jsonb_array_elements(j -> 'pesquisas') x
                      where x ->> 'id' = v_pid and (x ->> 'clientes')::int = 2
                        and (x ->> 'respostas')::int = 2) then
        raise exception 'pesquisas: %', j;
      end if;
      j := rtm.pesquisa_ajustar(v_pid, jsonb_build_object('nome', 'AUTOTESTE r05 b',
             'rotas', jsonb_build_object('T99', ''),
             'clientes', jsonb_build_array(jsonb_build_object('cod', 'T0003', 'nome', 'Cliente 3',
                                             'rota', 'T98', 'dev', ''))));
      if (j ->> 'redistribuidos')::int <> 2 or (j ->> 'clientes')::int <> 1
         or (j ->> 'versao') <> v_pid || '.2' then
        raise exception 'pesquisa_ajustar: %', j;
      end if;
      perform set_config('request.jwt.claim.sub', v_dev_auth::text, true);
      if rtm.minha_pesquisa(null) is not null then
        raise exception 'minha_pesquisa devia vir vazia para quem ficou sem cliente';
      end if;
      perform set_config('request.jwt.claim.sub', v_coord_auth::text, true);
      j := rtm.pesquisa_ajustar(v_pid, jsonb_build_object('status', 'encerrada'));
      if (j ->> 'status') <> 'encerrada' then raise exception 'encerrar: %', j; end if;

      raise exception 'AUTOTESTE_OK';
    exception when others then
      -- chegar aqui desfaz tudo o que o ensaio gravou
      if sqlerrm <> 'AUTOTESTE_OK' then
        raise exception 'PARE AQUI: o autoteste do r05 falhou (%). Nada foi alterado.', sqlerrm;
      end if;
      v_res := 'passou em ' || to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI');
    end;
  end if;

  if exists (select 1 from rtm.pesquisas where nome like 'AUTOTESTE r05%')
     or exists (select 1 from rtm.pesquisa_clientes where cod in ('T0001', 'T0002', 'T0003')) then
    raise exception 'PARE AQUI: sobrou linha do autoteste do r05. Nada foi alterado.';
  end if;

  insert into rtm.app_meta (chave, valor) values ('r05_autoteste', v_res)
  on conflict (chave) do update set valor = excluded.valor, ajustado_em = now();
end $$;

update rtm.app_meta set valor = 'r05', ajustado_em = now() where chave = 'versao_schema';

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- Esperado: 5 tabelas novas "fechada"; 7 funcoes "liberada so para quem esta
-- logado"; 3 ajudantes "ninguem chama de fora"; autoteste "passou em ...";
-- nenhuma linha de teste; versao r05.
-- ============================================================================
select item, resultado from (
  select 1 as o, 'tabela rtm.' || c.relname as item,
         case when c.relrowsecurity
                   and not has_table_privilege('authenticated', c.oid, 'select')
                   and not has_table_privilege('anon', c.oid, 'select')
                   and not exists (select 1 from pg_policies p
                                    where p.schemaname = 'rtm' and p.tablename = c.relname)
              then 'fechada' else 'ATENCAO: aberta' end as resultado
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'rtm' and c.relkind = 'r' and c.relname like 'pesquisa%'
  union all
  select 2, 'funcao ' || p.proname,
         case when has_function_privilege('authenticated', p.oid, 'execute')
                   and not has_function_privilege('anon', p.oid, 'execute')
              then 'liberada so para quem esta logado' else 'ATENCAO: confira' end
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'rtm'
     and p.proname in ('minha_pesquisa', 'gravar_pesquisas', 'pesquisa_publicar', 'pesquisa_ajustar',
                       'pesquisas', 'pesquisa_dados', 'acompanhamento_salvar')
  union all
  select 3, 'ajudante ' || p.proname,
         case when not has_function_privilege('authenticated', p.oid, 'execute')
                   and not has_function_privilege('anon', p.oid, 'execute')
              then 'ninguem chama de fora' else 'ATENCAO: confira' end
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'rtm' and p.proname like '\_pesquisa\_%'
  union all
  select 4, 'funcoes do rtm liberadas sem login',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 5, 'autoteste', coalesce((select valor from rtm.app_meta where chave = 'r05_autoteste'), 'ATENCAO: nao rodou')
  union all
  select 6, 'linhas de teste que sobraram',
         ((select count(*) from rtm.pesquisas where nome like 'AUTOTESTE%')
          + (select count(*) from rtm.pesquisa_clientes where cod like 'T000%'))::text
  union all
  select 7, 'pesquisas publicadas', (select count(*)::text from rtm.pesquisas)
  union all
  select 8, 'versao do esquema rtm', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
