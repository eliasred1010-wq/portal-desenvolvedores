-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r07 FRENTES DE TRABALHO, FORMULARIOS E
-- MAIS DE UMA PESQUISA ATIVA
-- Rodar no SQL Editor do Supabase do merch, inteiro, DEPOIS do r06.
-- Pode rodar de novo sem problema.
--
-- O QUE ESTE ARQUIVO FAZ
--   Cria o que o portal (Frentes de trabalho e Formularios) e o app (tela
--   "Meu dia") precisam para sair da demonstracao:
--     2 tabelas novas na pasta "rtm" (fechadas, como as outras):
--       formularios   as listas de perguntas montadas no portal
--       frentes       a ordem (a primeira e o foco) e o prazo de cada frente:
--                     a prospeccao e cada pesquisa
--     2 colunas novas em rtm.pesquisas:
--       formulario_id de qual formulario as perguntas vieram
--       perguntas     a copia das perguntas, tirada na hora de publicar
--                     (vazio = o questionario padrao que ja vem no app)
--     tira a trava "so uma pesquisa ativa por vez" (pesquisas_uma_ativa)
--     8 funcoes novas:
--       do app (desenvolvedor)  minhas_frentes, minhas_pesquisas
--       do portal (coordenador) frentes, frentes_salvar, formularios,
--                               formulario_salvar, pesquisa_respostas_do_dia
--       interna                 _formulario_confere
--     6 funcoes que ja existem recebem ajustes:
--       pesquisa_publicar  aceita "formulario", "perguntas" e "manter" (nao
--                          encerra as que estao em campo); se ja existe uma
--                          pesquisa publicada no mesmo segundo, o codigo da
--                          nova ganha "-2", "-3"... em vez de dar erro
--       pesquisa_ajustar   reativar aceita "manter" (nao encerra as outras)
--       pesquisas          devolve tambem o formulario de cada pesquisa
--       pesquisa_dados     devolve tambem o formulario e as perguntas; sem
--                          dizer qual pesquisa, abre a ativa mais nova
--       minha_pesquisa     (app antigo) traz a primeira pesquisa ativa de
--                          perguntas padrao; pesquisa de perguntas proprias
--                          so vai para o app novo, que sabe mostrar
--       gravar_pesquisas   igual a antes, com 2 ajustes: resposta sem o
--                          codigo da pesquisa vai para a pesquisa ativa em
--                          que aquele cliente esta; e a recusa diz de qual
--                          pesquisa e
--
-- O QUE ESTE ARQUIVO NAO FAZ
--   Nao apaga nem altera nenhuma pesquisa, cliente, resposta ou
--   acompanhamento que ja existe: a pesquisa que esta em campo continua
--   ativa, com tudo o que ja foi respondido. Nao mexe em roteiro, visitas,
--   mensagens nem desenvolvedores. Nao toca em nada do merch (pasta
--   "public") nem da auditoria.
--   O app e o portal que estao no ar hoje continuam funcionando igual depois
--   de rodar: as novidades so aparecem quando o app e o portal novos forem
--   publicados.
--
-- AUTOTESTE
--   Antes de terminar, o arquivo faz um ensaio com clientes de mentira:
--   salva um formulario, publica duas pesquisas ativas ao mesmo tempo (uma de
--   perguntas padrao e uma de perguntas proprias, com o mesmo cliente nas
--   duas), poe em ordem e da prazo, o desenvolvedor recebe e responde, o
--   coordenador le. O ensaio e desfeito logo em seguida: nao sobra nenhuma
--   linha dele. Se alguma etapa falhar, o arquivo para com "PARE AQUI" e NADA
--   e alterado.
--
-- DEPOIS DE RODAR
--   1. Rodar o t01 de novo (o ambiente de teste e refeito igual a producao).
--   2. O Band Auditoria manda um aviso "Banco rtm: mudou de r06 para r07". E
--      esperado.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.app_meta') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r06', 'r07')) then
    raise exception 'PARE AQUI: rode o r01 ate o r06 antes deste arquivo. Nada foi alterado.';
  end if;
  if to_regclass('rtm.pesquisas') is null
     or to_regprocedure('rtm.gravar_pesquisas(jsonb)') is null
     or to_regprocedure('rtm.desenvolvedor_criar(text, text)') is null then
    raise exception 'PARE AQUI: falta o r05 (pesquisa) ou o r06 (novo desenvolvedor). Nada foi alterado.';
  end if;
end $$;

begin;

-- ============================================================================
-- 1. TABELAS
-- ============================================================================

-- Os formularios montados no portal. "perguntas" e a lista como o portal
-- mandou: [ {id, t, tipo, ops: [[valor, texto]], opc, alerta: [valores],
--            se: {idDaPergunta: [valores]}} ]
-- Mudar um formulario nao muda as pesquisas ja publicadas: cada pesquisa
-- guarda a sua copia das perguntas.
create table if not exists rtm.formularios (
  id            text primary key check (id ~ '^[A-Za-z0-9_-]{3,40}$'),
  nome          text not null check (btrim(nome) <> ''),
  perguntas     jsonb not null check (jsonb_typeof(perguntas) = 'array'),
  criado_em     timestamptz not null default now(),
  criado_por    uuid references rtm.coordenadores(id),
  atualizado_em timestamptz not null default now()
);

-- A pesquisa passa a guardar de qual formulario veio e a copia das perguntas.
-- As pesquisas que ja existem ficam com os dois vazios = questionario padrao.
alter table rtm.pesquisas add column if not exists formulario_id text references rtm.formularios(id);
alter table rtm.pesquisas add column if not exists perguntas jsonb;

-- Mais de uma pesquisa pode ficar ativa ao mesmo tempo: sai a trava do r05.
drop index if exists rtm.pesquisas_uma_ativa;

-- A ordem e o prazo de cada frente de trabalho. id = 'prospeccao' ou o codigo
-- da pesquisa. A de menor ordem e o foco: o app mostra em destaque.
create table if not exists rtm.frentes (
  id             text primary key check (id ~ '^[A-Za-z0-9_-]{3,40}$'),
  tipo           text not null check (tipo in ('prospeccao', 'pesquisa')),
  inicio         date,
  prazo          date,
  ordem          integer not null default 1000,
  atualizada_em  timestamptz not null default now(),
  atualizada_por uuid references rtm.coordenadores(id),
  check (prazo is null or inicio is null or prazo >= inicio),
  check ((tipo = 'prospeccao') = (id = 'prospeccao'))
);

-- para o "Ao vivo" achar rapido o que foi respondido num dia
create index if not exists pesquisa_respostas_data on rtm.pesquisa_respostas (data);

-- Nascem fechadas, como as outras: so as funcoes abaixo leem e gravam.
alter table rtm.formularios enable row level security;
alter table rtm.frentes     enable row level security;

-- ============================================================================
-- 2. AJUDANTE (interno, ninguem de fora chama)
-- ============================================================================

-- Confere a lista de perguntas de um formulario (ao salvar o formulario e ao
-- publicar a pesquisa). Qualquer problema para tudo, com a explicacao.
-- Os tipos "numero" e "foto" ja sao aceitos aqui para o dia em que o portal e
-- o app passarem a oferecer.
create or replace function rtm._formulario_confere(p_perguntas jsonb) returns void
language plpgsql stable set search_path = '' as $$
declare
  q jsonb;
  o jsonb;
  n int := 0;
  v_id text;
  v_tipo text;
  v_dep text;
  v_x text;
  v_ids text[] := array[]::text[];
  v_vals text[];
  v_ops jsonb := '{}'::jsonb;    -- as opcoes de cada pergunta ja vista
begin
  if p_perguntas is null or jsonb_typeof(p_perguntas) <> 'array' or jsonb_array_length(p_perguntas) = 0 then
    raise exception 'Formulario sem perguntas. Nada foi gravado.';
  end if;
  if jsonb_array_length(p_perguntas) > 60 then
    raise exception 'O formulario pode ter no maximo 60 perguntas (vieram %). Nada foi gravado.',
      jsonb_array_length(p_perguntas);
  end if;
  if length(p_perguntas::text) > 60000 then
    raise exception 'Formulario grande demais. Nada foi gravado.';
  end if;

  for q in select * from jsonb_array_elements(p_perguntas) loop
    n := n + 1;
    if jsonb_typeof(q) <> 'object' then
      raise exception 'Pergunta %: formato invalido. Nada foi gravado.', n;
    end if;
    v_id := q ->> 'id';
    if v_id is null or v_id !~ '^[a-z0-9_]{1,24}$' then
      raise exception 'Pergunta %: identificacao invalida. Nada foi gravado.', n;
    end if;
    if v_id = any (v_ids) then
      raise exception 'Pergunta %: identificacao repetida (%). Nada foi gravado.', n, v_id;
    end if;
    if rtm._t(q, 't') is null or length(q ->> 't') > 240 then
      raise exception 'Pergunta %: falta o texto da pergunta, ou ele passa de 240 letras. Nada foi gravado.', n;
    end if;
    v_tipo := q ->> 'tipo';
    if v_tipo is null or v_tipo not in ('uma', 'varias', 'nota', 'texto', 'numero', 'foto') then
      raise exception 'Pergunta %: tipo desconhecido (%). Nada foi gravado.', n, coalesce(v_tipo, 'vazio');
    end if;

    -- as opcoes: [valor, texto]
    v_vals := array[]::text[];
    if v_tipo in ('uma', 'varias') then
      if jsonb_typeof(q -> 'ops') is distinct from 'array' or jsonb_array_length(q -> 'ops') < 2 then
        raise exception 'Pergunta %: precisa de pelo menos duas opcoes. Nada foi gravado.', n;
      end if;
      if jsonb_array_length(q -> 'ops') > 30 then
        raise exception 'Pergunta %: pode ter no maximo 30 opcoes. Nada foi gravado.', n;
      end if;
      for o in select * from jsonb_array_elements(q -> 'ops') loop
        if jsonb_typeof(o) <> 'array' or coalesce(o ->> 0, '') !~ '^[a-z0-9_]{1,24}$'
           or coalesce(btrim(o ->> 1), '') = '' or length(o ->> 1) > 120 then
          raise exception 'Pergunta %: ha uma opcao sem texto ou invalida. Nada foi gravado.', n;
        end if;
        if (o ->> 0) = any (v_vals) then
          raise exception 'Pergunta %: ha opcoes repetidas. Nada foi gravado.', n;
        end if;
        v_vals := v_vals || (o ->> 0);
      end loop;
    end if;

    -- as opcoes que abrem acompanhamento tem de existir na pergunta
    if q ? 'alerta' and jsonb_typeof(q -> 'alerta') <> 'null' then
      if jsonb_typeof(q -> 'alerta') <> 'array' then
        raise exception 'Pergunta %: a marca de acompanhamento veio em formato invalido. Nada foi gravado.', n;
      end if;
      for v_x in select jsonb_array_elements_text(q -> 'alerta') loop
        if not (v_x = any (v_vals)) then
          raise exception 'Pergunta %: o acompanhamento aponta para uma opcao que nao existe. Nada foi gravado.', n;
        end if;
      end loop;
    end if;

    -- "so aparece se": a outra pergunta vem antes e a resposta existe nela
    if q ? 'se' and jsonb_typeof(q -> 'se') <> 'null' then
      if jsonb_typeof(q -> 'se') <> 'object' then
        raise exception 'Pergunta %: a condicao veio em formato invalido. Nada foi gravado.', n;
      end if;
      for v_dep, o in select key, value from jsonb_each(q -> 'se') loop
        if not (v_dep = any (v_ids)) then
          raise exception 'Pergunta %: depende de uma pergunta que nao vem antes dela. Nada foi gravado.', n;
        end if;
        if jsonb_typeof(o) <> 'array' or jsonb_array_length(o) = 0 then
          raise exception 'Pergunta %: a condicao esta sem a resposta esperada. Nada foi gravado.', n;
        end if;
        for v_x in select jsonb_array_elements_text(o) loop
          if not ((v_ops -> v_dep) ? v_x) then
            raise exception 'Pergunta %: depende de uma resposta que nao existe na outra pergunta. Nada foi gravado.', n;
          end if;
        end loop;
      end loop;
    end if;

    v_ids := v_ids || v_id;
    v_ops := v_ops || jsonb_build_object(v_id, to_jsonb(v_vals));
  end loop;
end $$;

-- ============================================================================
-- 3. APP DO DESENVOLVEDOR
-- ============================================================================

-- A ordem e o prazo das frentes deste desenvolvedor: a prospeccao e as
-- pesquisas ativas em que ele tem cliente. O app usa para escolher o destaque
-- da tela inicial e mostrar o prazo.
create or replace function rtm.minhas_frentes() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
begin
  return jsonb_build_object('ok', true, 'frentes', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', f.id, 'tipo', f.tipo,
             'inicio', to_char(f.inicio, 'YYYY-MM-DD'), 'prazo', to_char(f.prazo, 'YYYY-MM-DD'),
             'ordem', f.ordem) order by f.ordem, f.id)
      from rtm.frentes f
     where f.tipo = 'prospeccao'
        or exists (select 1 from rtm.pesquisas q
                    where q.id = f.id and q.status = 'ativa'
                      and exists (select 1 from rtm.pesquisa_clientes c
                                   where c.pesquisa_id = q.id and c.desenvolvedor_id = v_dev))),
    '[]'::jsonb));
end $$;

-- Todas as pesquisas ativas em que este desenvolvedor tem cliente, na ordem
-- das frentes. p_versoes = o que o app ja tem: { "codigoDaPesquisa": "versao" }
--   o app ja tem esta versao -> { id, versao, igual: true }
--   senao -> a lista de clientes, as perguntas (vazio = questionario padrao) e
--            o que ja foi respondido nesses clientes
create or replace function rtm.minhas_pesquisas(p_versoes jsonb default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  p record;
  v_versao text;
  saida jsonb := '[]'::jsonb;
begin
  for p in
    select q.id, q.nome, q.revisao, q.perguntas
      from rtm.pesquisas q
      left join rtm.frentes f on f.id = q.id
     where q.status = 'ativa'
       and exists (select 1 from rtm.pesquisa_clientes c
                    where c.pesquisa_id = q.id and c.desenvolvedor_id = v_dev)
     order by coalesce(f.ordem, 100000), q.criada_em, q.id
  loop
    v_versao := p.id || '.' || p.revisao;
    if jsonb_typeof(p_versoes) = 'object' and (p_versoes ->> p.id) = v_versao then
      saida := saida || jsonb_build_object('id', p.id, 'versao', v_versao, 'igual', true);
    else
      saida := saida || jsonb_build_object('id', p.id, 'versao', v_versao, 'nome', p.nome,
        'perguntas', p.perguntas,
        'clientes', coalesce((
          select jsonb_agg(jsonb_build_object(
                   'cod', c.cod, 'nome', coalesce(c.nome, ''), 'lat', c.lat, 'lon', c.lon,
                   'rota', coalesce(c.rota, ''), 'bairro', coalesce(c.bairro, ''),
                   'cidade', coalesce(c.cidade, ''), 'seg', coalesce(c.segmento, ''),
                   'consultor', coalesce(c.consultor, '')) order by c.rota, c.nome, c.cod)
            from rtm.pesquisa_clientes c
           where c.pesquisa_id = p.id and c.desenvolvedor_id = v_dev), '[]'::jsonb),
        'respostas', coalesce((
          select jsonb_agg(rtm._pesquisa_resposta_json(r, null) order by r.recebido_em)
            from rtm.pesquisa_respostas r
            join rtm.pesquisa_clientes c on c.pesquisa_id = r.pesquisa_id and c.cod = r.cod
           where r.pesquisa_id = p.id and c.desenvolvedor_id = v_dev), '[]'::jsonb));
    end if;
  end loop;
  return jsonb_build_object('ok', true, 'pesquisas', saida);
end $$;

-- A funcao do app ANTIGO (o que so conhece uma pesquisa por vez e so sabe as
-- perguntas padrao). Traz a primeira pesquisa ativa de perguntas padrao em
-- que este desenvolvedor tem cliente, na ordem das frentes. Pesquisa de
-- perguntas proprias nao vem por aqui: so pelo minhas_pesquisas.
--   sem pesquisa, ou sem cliente para ele -> nulo (o modulo some do app)
--   o app ja tem esta versao              -> { versao, igual: true }
create or replace function rtm.minha_pesquisa(p_versao text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  p rtm.pesquisas;
  v_versao text;
begin
  select q.* into p
    from rtm.pesquisas q
    left join rtm.frentes f on f.id = q.id
   where q.status = 'ativa' and q.perguntas is null
     and exists (select 1 from rtm.pesquisa_clientes c
                  where c.pesquisa_id = q.id and c.desenvolvedor_id = v_dev)
   order by coalesce(f.ordem, 100000), q.criada_em, q.id
   limit 1;
  if p.id is null then return null; end if;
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

-- Recebe as pesquisas respondidas no app. Uma linha por cliente E POR
-- PESQUISA: voltar ao cliente ou corrigir regrava a linha (a anterior fica
-- guardada). O mesmo cliente pode estar em duas pesquisas ativas; cada
-- resposta vai para a pesquisa que o app informou.
-- Os acompanhamentos vem prontos do app, em "acomp". O que a resposta nova
-- deixou de pedir e ninguem comecou a tratar e cancelado; "voltar ao cliente"
-- vira resolvido quando o desenvolvedor volta.
-- Nada e recusado em silencio: o que nao entrou volta em "recusadas", com o
-- codigo do cliente e o da pesquisa.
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

    -- de qual pesquisa: a que o app informou; sem isso, a pesquisa ativa em
    -- que este cliente esta (primeiro a que e deste desenvolvedor, depois a
    -- mais antiga)
    v_pid := coalesce(rtm._t(v, 'pesquisa'),
                      nullif(regexp_replace(coalesce(rtm._t(v, 'versao'), ''), '\.[0-9]+$', ''), ''));
    if v_pid is null or not exists (select 1 from rtm.pesquisas where id = v_pid) then
      v_pid := null;
      select q.id into v_pid
        from rtm.pesquisas q
        join rtm.pesquisa_clientes c on c.pesquisa_id = q.id and c.cod = v_cod
       where q.status = 'ativa'
       order by (c.desenvolvedor_id = v_dev) desc nulls last, q.criada_em, q.id
       limit 1;
    end if;
    if v_pid is null or not exists (select 1 from rtm.pesquisa_clientes c
                                     where c.pesquisa_id = v_pid and c.cod = v_cod) then
      recusadas := recusadas || jsonb_build_object('cod', v_cod, 'pesquisa', v_pid,
                                  'motivo', 'cliente fora da pesquisa');
      continue;
    end if;

    v_sit := rtm._t(v, 'situacao');
    v_r := v -> 'r';
    if v_sit is null or v_sit !~ '^[a-z0-9_]{1,30}$' or v_r is null or jsonb_typeof(v_r) <> 'object' then
      recusadas := recusadas || jsonb_build_object('cod', v_cod, 'pesquisa', v_pid,
                                  'motivo', 'pesquisa sem a situacao ou sem as respostas');
      continue;
    end if;
    if length(v_r::text) > 20000 then
      recusadas := recusadas || jsonb_build_object('cod', v_cod, 'pesquisa', v_pid,
                                  'motivo', 'respostas grandes demais');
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
-- 4. PORTAL DO COORDENADOR: FRENTES E FORMULARIOS
-- ============================================================================

-- A ordem e o prazo de todas as frentes (a prospeccao e as pesquisas).
create or replace function rtm.frentes() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform rtm._exige_coord();
  return jsonb_build_object('ok', true, 'frentes', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', f.id, 'tipo', f.tipo,
             'inicio', to_char(f.inicio, 'YYYY-MM-DD'), 'prazo', to_char(f.prazo, 'YYYY-MM-DD'),
             'ordem', f.ordem) order by f.ordem, f.id)
      from rtm.frentes f
     where f.tipo = 'prospeccao'
        or exists (select 1 from rtm.pesquisas q where q.id = f.id)), '[]'::jsonb));
end $$;

-- Guarda a ordem e o prazo das frentes, tudo ou nada. O portal manda a lista
-- inteira que esta na tela:
--   [ {id: 'prospeccao' ou o codigo da pesquisa, inicio, prazo, ordem} ]
-- As datas vem como 2026-12-01 (ou vazias). A frente que nao veio na lista
-- fica como estava.
create or replace function rtm.frentes_salvar(p_frentes jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  f jsonb;
  v_id text;
  v_tipo text;
  v_ini date;
  v_fim date;
  v_vistos text[] := array[]::text[];
  n int := 0;
begin
  if p_frentes is null or jsonb_typeof(p_frentes) <> 'array' or jsonb_array_length(p_frentes) = 0 then
    raise exception 'Envio sem a lista das frentes. Nada foi gravado.';
  end if;
  if jsonb_array_length(p_frentes) > 50 then
    raise exception 'Mande no maximo 50 frentes por vez (vieram %). Nada foi gravado.',
      jsonb_array_length(p_frentes);
  end if;

  for f in select * from jsonb_array_elements(p_frentes) loop
    n := n + 1;
    v_id := rtm._t(f, 'id');
    if v_id is null then
      raise exception 'A frente % da lista veio sem identificacao. Nada foi gravado.', n;
    end if;
    if v_id = any (v_vistos) then
      raise exception 'A frente % veio repetida na lista. Nada foi gravado.', v_id;
    end if;
    v_vistos := v_vistos || v_id;

    if v_id = 'prospeccao' then
      v_tipo := 'prospeccao';
    elsif exists (select 1 from rtm.pesquisas q where q.id = v_id) then
      v_tipo := 'pesquisa';
    else
      raise exception 'Frente % nao encontrada: nao e a prospeccao nem uma pesquisa publicada. Nada foi gravado.', v_id;
    end if;

    v_ini := null;
    v_fim := null;
    if rtm._t(f, 'inicio') is not null then
      v_ini := rtm._data(f ->> 'inicio');
      if v_ini is null then
        raise exception 'Frente %: data de comeco invalida (%). Nada foi gravado.', v_id, f ->> 'inicio';
      end if;
    end if;
    if rtm._t(f, 'prazo') is not null then
      v_fim := rtm._data(f ->> 'prazo');
      if v_fim is null then
        raise exception 'Frente %: prazo final invalido (%). Nada foi gravado.', v_id, f ->> 'prazo';
      end if;
    end if;
    if v_ini is not null and v_fim is not null and v_fim < v_ini then
      raise exception 'Frente %: o prazo final nao pode ser antes do comeco. Nada foi gravado.', v_id;
    end if;

    insert into rtm.frentes as t (id, tipo, inicio, prazo, ordem, atualizada_por)
    values (v_id, v_tipo, v_ini, v_fim,
            least(greatest(coalesce(round(rtm._n(f ->> 'ordem')), n), 1), 9999)::integer, v_coord)
    on conflict (id) do update set
      inicio = excluded.inicio,
      prazo = excluded.prazo,
      ordem = excluded.ordem,
      atualizada_em = now(),
      atualizada_por = excluded.atualizada_por;
  end loop;

  return jsonb_build_object('ok', true, 'frentes', n);
end $$;

-- Os formularios, em ordem de nome. "emUso" = em quantas pesquisas ATIVAS o
-- formulario esta.
create or replace function rtm.formularios() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform rtm._exige_coord();
  return jsonb_build_object('ok', true, 'formularios', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', f.id, 'nome', f.nome, 'perguntas', f.perguntas,
             'criadoEm', f.criado_em, 'atualizadoEm', f.atualizado_em,
             'emUso', (select count(*) from rtm.pesquisas q
                        where q.formulario_id = f.id and q.status = 'ativa'))
             order by lower(f.nome), f.id)
      from rtm.formularios f), '[]'::jsonb));
end $$;

-- Cria um formulario (sem "id") ou regrava um que ja existe (com "id").
--   { id, nome, perguntas: [ ... ] }
-- Regravar nao muda as pesquisas ja publicadas com ele.
create or replace function rtm.formulario_salvar(p_formulario jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  v_id text := rtm._t(p_formulario, 'id');
  v_nome text := left(btrim(regexp_replace(coalesce(p_formulario ->> 'nome', ''), '\s+', ' ', 'g')), 80);
  v_base text;
  k int := 1;
begin
  if length(v_nome) < 3 then
    raise exception 'De um nome ao formulario (pelo menos 3 letras). Nada foi gravado.';
  end if;
  perform rtm._formulario_confere(p_formulario -> 'perguntas');
  if exists (select 1 from rtm.formularios f
              where lower(f.nome) = lower(v_nome) and f.id is distinct from v_id) then
    raise exception 'Ja existe um formulario com o nome "%". Escolha outro nome. Nada foi gravado.', v_nome;
  end if;

  if v_id is null then
    v_base := 'FM' || to_char(now() at time zone 'America/Sao_Paulo', 'YYYYMMDD-HH24MISS');
    v_id := v_base;
    while exists (select 1 from rtm.formularios where id = v_id) loop
      k := k + 1;
      if k > 9 then
        raise exception 'Formularios demais criados neste mesmo segundo. Tente de novo.';
      end if;
      v_id := v_base || '-' || k;
    end loop;
    insert into rtm.formularios (id, nome, perguntas, criado_por)
    values (v_id, v_nome, p_formulario -> 'perguntas', v_coord);
  else
    update rtm.formularios
       set nome = v_nome, perguntas = p_formulario -> 'perguntas', atualizado_em = now()
     where id = v_id;
    if not found then
      raise exception 'Formulario % nao encontrado. Nada foi gravado.', v_id;
    end if;
  end if;

  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- ============================================================================
-- 5. PORTAL DO COORDENADOR: PESQUISA (as funcoes do r05, ajustadas)
-- ============================================================================

-- Publica uma pesquisa nova, tudo ou nada.
--   { nome, escopo, baseVersao,
--     formulario : o codigo do formulario (opcional),
--     perguntas  : a copia das perguntas dele (vazio = questionario padrao),
--     manter     : true = as pesquisas que estao ativas CONTINUAM ativas;
--                  sem isso, elas sao encerradas, como sempre foi (as
--                  respostas ficam guardadas),
--     clientes: [ {cod, nome, lat, lon, rota, bairro, cidade, seg, consultor,
--                  sv, gc, dev} ] }      dev = login (dc1) ou vazio
create or replace function rtm.pesquisa_publicar(p_pesquisa jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  v_form text := rtm._t(p_pesquisa, 'formulario');
  v_perg jsonb := p_pesquisa -> 'perguntas';
  v_manter boolean := coalesce((p_pesquisa ->> 'manter') = 'true', false);
  v_base text;
  v_id text;
  k int := 1;
  n int;
begin
  if rtm._t(p_pesquisa, 'nome') is null then
    raise exception 'Pesquisa sem nome. Nada foi publicado.';
  end if;
  perform rtm._pesquisa_confere_clientes(p_pesquisa -> 'clientes');

  -- as perguntas proprias
  if v_perg is not null and jsonb_typeof(v_perg) = 'null' then v_perg := null; end if;
  if v_form is not null and not exists (select 1 from rtm.formularios where id = v_form) then
    raise exception 'Formulario % nao encontrado. Nada foi publicado.', v_form;
  end if;
  if v_form is not null and v_perg is null then
    raise exception 'A pesquisa veio com o formulario mas sem as perguntas. Nada foi publicado.';
  end if;
  if v_perg is not null then
    perform rtm._formulario_confere(v_perg);
  end if;

  if v_manter and (select count(*) from rtm.pesquisas where status = 'ativa') >= 8 then
    raise exception 'Ja ha 8 pesquisas ativas. Encerre uma antes de publicar outra. Nada foi publicado.';
  end if;

  v_base := 'PQ' || to_char(now() at time zone 'America/Sao_Paulo', 'YYYYMMDD-HH24MISS');
  v_id := v_base;
  while exists (select 1 from rtm.pesquisas where id = v_id) loop
    k := k + 1;
    if k > 9 then
      raise exception 'Pesquisas demais publicadas neste mesmo segundo. Tente de novo.';
    end if;
    v_id := v_base || '-' || k;
  end loop;

  if not v_manter then
    update rtm.pesquisas set status = 'encerrada', encerrada_em = now(), atualizada_em = now()
     where status = 'ativa';
  end if;
  insert into rtm.pesquisas (id, nome, escopo, base_versao, criada_por, formulario_id, perguntas)
  values (v_id, left(rtm._t(p_pesquisa, 'nome'), 120), left(rtm._t(p_pesquisa, 'escopo'), 300),
          left(rtm._t(p_pesquisa, 'baseVersao'), 60), v_coord, v_form, v_perg);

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
--   status    : 'encerrada' ou 'ativa'. Reativar encerra as que estiverem
--               ativas, como sempre foi; com manter: true elas continuam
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
    if coalesce((p_mudanca ->> 'manter') = 'true', false) then
      if (select count(*) from rtm.pesquisas where status = 'ativa' and id <> p_id) >= 8 then
        raise exception 'Ja ha 8 pesquisas ativas. Encerre uma antes de reativar outra. Nada foi alterado.';
      end if;
    else
      update rtm.pesquisas set status = 'encerrada', encerrada_em = now(), atualizada_em = now()
       where status = 'ativa' and id <> p_id;
    end if;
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
             'formulario', coalesce(p.formulario_id, ''), 'proprias', p.perguntas is not null,
             'clientes', (select count(*) from rtm.pesquisa_clientes c where c.pesquisa_id = p.id),
             'respostas', (select count(*) from rtm.pesquisa_respostas r where r.pesquisa_id = p.id),
             'acompanhamentos', (select count(*) from rtm.pesquisa_acompanhamentos a
                                  where a.pesquisa_id = p.id and a.status in ('aberto', 'tratando')))
             order by p.criada_em desc, p.id desc)
      from rtm.pesquisas p), '[]'::jsonb));
end $$;

-- Tudo de uma pesquisa para o portal. Sem p_id = a ativa mais nova (sem
-- nenhuma ativa, a mais nova de todas).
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
    select * into p from rtm.pesquisas
     order by (status = 'ativa') desc, criada_em desc, id desc limit 1;
  else
    select * into p from rtm.pesquisas where id = p_id;
  end if;
  if p.id is null then return jsonb_build_object('ok', true, 'pesquisa', null); end if;

  v_versao := p.id || '.' || p.revisao;
  saida := jsonb_build_object('ok', true, 'agora', now(),
    'pesquisa', jsonb_build_object('id', p.id, 'versao', v_versao, 'nome', p.nome,
      'escopo', coalesce(p.escopo, ''), 'baseVersao', coalesce(p.base_versao, ''),
      'status', p.status, 'criadaEm', p.criada_em, 'encerradaEm', p.encerrada_em,
      'formulario', coalesce(p.formulario_id, ''), 'perguntas', p.perguntas));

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

-- O que foi respondido num dia, em TODAS as pesquisas (ativas ou encerradas),
-- com o nome e o lugar do cliente. E para o "Ao vivo" mostrar o trajeto do
-- desenvolvedor mesmo quando ha mais de uma pesquisa em campo.
--   p_data: 25/11/2026 ou 2026-11-25; vazio = hoje
create or replace function rtm.pesquisa_respostas_do_dia(p_data text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dia date;
begin
  perform rtm._exige_coord();
  if nullif(btrim(p_data), '') is null then
    v_dia := (now() at time zone 'America/Sao_Paulo')::date;
  else
    v_dia := rtm._data(p_data);
    if v_dia is null then raise exception 'Data invalida (%).', p_data; end if;
  end if;
  return jsonb_build_object('ok', true, 'data', to_char(v_dia, 'DD/MM/YYYY'),
    'respostas', coalesce((
      select jsonb_agg(rtm._pesquisa_resposta_json(r, d.login)
                       || jsonb_build_object('nome', coalesce(c.nome, ''), 'lat', c.lat, 'lon', c.lon,
                                             'rota', coalesce(c.rota, ''), 'pesquisaNome', q.nome)
                       order by r.hora, r.id)
        from rtm.pesquisa_respostas r
        join rtm.pesquisa_clientes c on c.pesquisa_id = r.pesquisa_id and c.cod = r.cod
        join rtm.pesquisas q on q.id = r.pesquisa_id
        left join rtm.desenvolvedores d on d.id = r.desenvolvedor_id
       where r.data = v_dia), '[]'::jsonb));
end $$;

-- ============================================================================
-- 6. QUEM PODE CHAMAR O QUE
--   As 2 tabelas novas ficam fechadas. As funcoes publicas sao liberadas so
--   para quem esta logado; o ajudante ninguem chama de fora.
-- ============================================================================
revoke all on rtm.formularios, rtm.frentes from public, anon, authenticated;
revoke all on all sequences in schema rtm from public, anon, authenticated;

revoke execute on function
  rtm._formulario_confere(jsonb),
  rtm.minhas_frentes(), rtm.minhas_pesquisas(jsonb),
  rtm.minha_pesquisa(text), rtm.gravar_pesquisas(jsonb),
  rtm.frentes(), rtm.frentes_salvar(jsonb), rtm.formularios(), rtm.formulario_salvar(jsonb),
  rtm.pesquisa_publicar(jsonb), rtm.pesquisa_ajustar(text, jsonb), rtm.pesquisas(),
  rtm.pesquisa_dados(text, text, timestamptz), rtm.pesquisa_respostas_do_dia(text)
from public, anon, authenticated;

grant execute on function
  rtm.minhas_frentes(), rtm.minhas_pesquisas(jsonb),
  rtm.minha_pesquisa(text), rtm.gravar_pesquisas(jsonb),
  rtm.frentes(), rtm.frentes_salvar(jsonb), rtm.formularios(), rtm.formulario_salvar(jsonb),
  rtm.pesquisa_publicar(jsonb), rtm.pesquisa_ajustar(text, jsonb), rtm.pesquisas(),
  rtm.pesquisa_dados(text, text, timestamptz), rtm.pesquisa_respostas_do_dia(text)
to authenticated;

-- ============================================================================
-- 7. AUTOTESTE (um ensaio com clientes de mentira, desfeito logo em seguida)
--   O ensaio roda dentro de um bloco que termina sempre com um erro
--   proposital: e esse erro que desfaz tudo o que o ensaio gravou. Se o erro
--   for outro, o arquivo inteiro para e nada e alterado.
--   Para o ensaio nao se misturar com a pesquisa de verdade, ele comeca
--   tirando do caminho as pesquisas ativas; isso tambem e desfeito no fim, e
--   o arquivo confere que elas continuam ativas.
-- ============================================================================
do $$
declare
  v_coord_auth uuid;
  v_dev_auth uuid;
  v_dev_login text;
  v_form text;
  v_a text;
  v_b text;
  v_c text;
  v_perg jsonb := '[
    {"id":"p1","t":"Tem geladeira da BAND?","tipo":"uma","ops":[["o1","Sim"],["o2","Nao"]],"alerta":["o2"]},
    {"id":"p2","t":"Quantas portas?","tipo":"uma","ops":[["o1","Uma"],["o2","Duas"]],"se":{"p1":["o1"]},"opc":true},
    {"id":"p3","t":"Nota do atendimento","tipo":"nota"},
    {"id":"p4","t":"Comentario","tipo":"texto","opc":true}]'::jsonb;
  j jsonb;
  v_ok boolean;
  v_ativas int;
  v_respostas bigint;
  v_res text;
begin
  select count(*) into v_ativas from rtm.pesquisas where status = 'ativa';
  select count(*) into v_respostas from rtm.pesquisa_respostas;
  select auth_id into v_coord_auth from rtm.coordenadores
   where ativo and auth_id is not null order by criado_em limit 1;
  select auth_id, login into v_dev_auth, v_dev_login from rtm.desenvolvedores
   where ativo and auth_id is not null order by ordem limit 1;

  if v_coord_auth is null or v_dev_auth is null then
    v_res := 'NAO RODOU: falta um coordenador ou um desenvolvedor com conta ligada';
  else
    begin
      -- tira do caminho as pesquisas de verdade (desfeito no fim do ensaio)
      update rtm.pesquisas set status = 'encerrada' where status = 'ativa';

      -- ---------------------------------------------------------- formulario
      perform set_config('request.jwt.claim.sub', v_coord_auth::text, true);

      v_ok := false;
      begin
        perform rtm.formulario_salvar(jsonb_build_object('nome', 'AUTOTESTE r07 ruim', 'perguntas',
          '[{"id":"p1","t":"So uma opcao","tipo":"uma","ops":[["o1","Sim"]]}]'::jsonb));
      exception when others then v_ok := true;
      end;
      if not v_ok then raise exception 'formulario_salvar aceitou pergunta com uma opcao so'; end if;

      v_ok := false;
      begin
        perform rtm.formulario_salvar(jsonb_build_object('nome', 'AUTOTESTE r07 ruim', 'perguntas',
          '[{"id":"p1","t":"Depende da seguinte","tipo":"texto","se":{"p2":["o1"]}},
            {"id":"p2","t":"Pergunta dois","tipo":"uma","ops":[["o1","Sim"],["o2","Nao"]]}]'::jsonb));
      exception when others then v_ok := true;
      end;
      if not v_ok then raise exception 'formulario_salvar aceitou condicao sobre pergunta que vem depois'; end if;

      j := rtm.formulario_salvar(jsonb_build_object('nome', 'AUTOTESTE r07 formulario', 'perguntas', v_perg));
      v_form := j ->> 'id';
      if v_form is null then raise exception 'formulario_salvar (novo): %', j; end if;
      j := rtm.formulario_salvar(jsonb_build_object('id', v_form, 'nome', 'AUTOTESTE r07 formulario b',
                                                    'perguntas', v_perg));
      if (j ->> 'id') is distinct from v_form then raise exception 'formulario_salvar (regravar): %', j; end if;
      j := rtm.formularios();
      if not exists (select 1 from jsonb_array_elements(j -> 'formularios') e
                      where e ->> 'id' = v_form and e ->> 'nome' = 'AUTOTESTE r07 formulario b'
                        and jsonb_array_length(e -> 'perguntas') = 4 and (e ->> 'emUso')::int = 0) then
        raise exception 'formularios nao devolveu o formulario salvo';
      end if;

      -- ------------------------------------- duas pesquisas ativas ao mesmo tempo
      -- A: perguntas padrao.  B: perguntas do formulario, mantendo a A ativa.
      -- O cliente T0001 esta nas duas.
      j := rtm.pesquisa_publicar(jsonb_build_object('nome', 'AUTOTESTE r07 A', 'escopo', 'teste',
             'clientes', jsonb_build_array(
               jsonb_build_object('cod', 'T0001', 'nome', 'Cliente de teste 1', 'lat', -16.68,
                                  'lon', -49.26, 'rota', 'T99', 'seg', 'TESTE', 'dev', v_dev_login),
               jsonb_build_object('cod', 'T0002', 'nome', 'Cliente de teste 2', 'lat', -16.69,
                                  'lon', -49.27, 'rota', 'T99', 'seg', 'TESTE', 'dev', v_dev_login))));
      v_a := j ->> 'id';
      if v_a is null or (j ->> 'clientes')::int <> 2 then raise exception 'publicar A: %', j; end if;

      v_ok := false;
      begin
        perform rtm.pesquisa_publicar(jsonb_build_object('nome', 'AUTOTESTE r07 ruim', 'manter', true,
          'formulario', 'FM-NAO-EXISTE', 'perguntas', v_perg,
          'clientes', jsonb_build_array(jsonb_build_object('cod', 'T0009', 'dev', v_dev_login))));
      exception when others then v_ok := true;
      end;
      if not v_ok then raise exception 'pesquisa_publicar aceitou um formulario que nao existe'; end if;

      j := rtm.pesquisa_publicar(jsonb_build_object('nome', 'AUTOTESTE r07 B', 'escopo', 'teste',
             'formulario', v_form, 'perguntas', v_perg, 'manter', true,
             'clientes', jsonb_build_array(
               jsonb_build_object('cod', 'T0001', 'nome', 'Cliente de teste 1', 'lat', -16.68,
                                  'lon', -49.26, 'rota', 'T99', 'seg', 'TESTE', 'dev', v_dev_login),
               jsonb_build_object('cod', 'T0003', 'nome', 'Cliente de teste 3', 'lat', -16.70,
                                  'lon', -49.28, 'rota', 'T98', 'seg', 'TESTE', 'dev', v_dev_login))));
      v_b := j ->> 'id';
      if v_b is null or v_b = v_a or (j ->> 'clientes')::int <> 2 then raise exception 'publicar B: %', j; end if;
      if (select count(*) from rtm.pesquisas where status = 'ativa') <> 2 then
        raise exception 'publicar com "manter" nao deixou as duas pesquisas ativas';
      end if;
      if not exists (select 1 from rtm.pesquisas where id = v_b and formulario_id = v_form
                                                   and jsonb_array_length(perguntas) = 4)
         or not exists (select 1 from rtm.pesquisas where id = v_a and perguntas is null) then
        raise exception 'as perguntas nao ficaram guardadas na pesquisa certa';
      end if;
      j := rtm.formularios();
      if not exists (select 1 from jsonb_array_elements(j -> 'formularios') e
                      where e ->> 'id' = v_form and (e ->> 'emUso')::int = 1) then
        raise exception 'formularios nao contou a pesquisa ativa que usa o formulario';
      end if;

      -- ------------------------------------------------------ ordem e prazo
      v_ok := false;
      begin
        perform rtm.frentes_salvar(jsonb_build_array(
          jsonb_build_object('id', v_b, 'inicio', '2026-12-10', 'prazo', '2026-12-01', 'ordem', 1)));
      exception when others then v_ok := true;
      end;
      if not v_ok then raise exception 'frentes_salvar aceitou prazo antes do comeco'; end if;

      v_ok := false;
      begin
        perform rtm.frentes_salvar(jsonb_build_array(
          jsonb_build_object('id', 'PQ-NAO-EXISTE', 'ordem', 1)));
      exception when others then v_ok := true;
      end;
      if not v_ok then raise exception 'frentes_salvar aceitou uma frente que nao existe'; end if;

      j := rtm.frentes_salvar(jsonb_build_array(
             jsonb_build_object('id', v_b, 'tipo', 'pesquisa', 'inicio', '2026-12-01',
                                'prazo', '2026-12-10', 'ordem', 1),
             jsonb_build_object('id', 'prospeccao', 'tipo', 'prospeccao', 'inicio', null,
                                'prazo', '2026-12-31', 'ordem', 2),
             jsonb_build_object('id', v_a, 'tipo', 'pesquisa', 'inicio', null, 'prazo', null, 'ordem', 3)));
      if (j ->> 'frentes')::int <> 3 then raise exception 'frentes_salvar: %', j; end if;
      j := rtm.frentes();
      if not exists (select 1 from jsonb_array_elements(j -> 'frentes') e
                      where e ->> 'id' = v_b and e ->> 'tipo' = 'pesquisa' and e ->> 'inicio' = '2026-12-01'
                        and e ->> 'prazo' = '2026-12-10' and (e ->> 'ordem')::int = 1)
         or not exists (select 1 from jsonb_array_elements(j -> 'frentes') e
                         where e ->> 'id' = 'prospeccao' and e ->> 'inicio' is null
                           and e ->> 'prazo' = '2026-12-31' and (e ->> 'ordem')::int = 2)
         or not exists (select 1 from jsonb_array_elements(j -> 'frentes') e
                         where e ->> 'id' = v_a and e ->> 'prazo' is null and (e ->> 'ordem')::int = 3) then
        raise exception 'frentes nao devolveu a ordem e os prazos guardados';
      end if;

      -- --------------------------------------------- o desenvolvedor recebe
      perform set_config('request.jwt.claim.sub', v_dev_auth::text, true);
      j := rtm.minhas_frentes();
      if (select count(*) from jsonb_array_elements(j -> 'frentes') e
           where e ->> 'id' in (v_a, v_b, 'prospeccao')) <> 3 then
        raise exception 'minhas_frentes: %', j;
      end if;

      j := rtm.minhas_pesquisas(null);
      if jsonb_array_length(j -> 'pesquisas') <> 2
         or (j -> 'pesquisas' -> 0 ->> 'id') is distinct from v_b
         or (j -> 'pesquisas' -> 1 ->> 'id') is distinct from v_a then
        raise exception 'minhas_pesquisas nao trouxe as duas pesquisas na ordem das frentes';
      end if;
      if jsonb_typeof(j -> 'pesquisas' -> 0 -> 'perguntas') is distinct from 'array'
         or jsonb_array_length(j -> 'pesquisas' -> 0 -> 'perguntas') <> 4
         or jsonb_typeof(j -> 'pesquisas' -> 1 -> 'perguntas') is distinct from 'null'
         or jsonb_array_length(j -> 'pesquisas' -> 0 -> 'clientes') <> 2
         or jsonb_array_length(j -> 'pesquisas' -> 1 -> 'clientes') <> 2 then
        raise exception 'minhas_pesquisas nao trouxe as perguntas ou os clientes de cada pesquisa';
      end if;

      j := rtm.minhas_pesquisas(jsonb_build_object(v_a, v_a || '.1', v_b, 'outra'));
      if (j -> 'pesquisas' -> 1 ->> 'igual') is distinct from 'true'
         or ((j -> 'pesquisas' -> 0) ? 'igual')
         or not ((j -> 'pesquisas' -> 0) ? 'clientes') then
        raise exception 'minhas_pesquisas nao reconheceu a versao que o app ja tem';
      end if;

      -- o app antigo so recebe a pesquisa de perguntas padrao
      j := rtm.minha_pesquisa(null);
      if j is null or (j ->> 'id') is distinct from v_a or jsonb_array_length(j -> 'clientes') <> 2 then
        raise exception 'minha_pesquisa (app antigo) devia trazer a pesquisa de perguntas padrao';
      end if;
      if (rtm.minha_pesquisa(v_a || '.1') ->> 'igual') is distinct from 'true' then
        raise exception 'minha_pesquisa nao reconheceu a versao que o app ja tem';
      end if;

      -- ---------------------------------------------------------- responde
      -- T0001 nas duas pesquisas; T0003 sem dizer a pesquisa (vai para a B, a
      -- unica em que ele esta); T0002 na pesquisa errada e T9999 que nao existe
      j := rtm.gravar_pesquisas(jsonb_build_array(
        jsonb_build_object('cod', 'T0001', 'pesquisa', v_a, 'situacao', 'falou',
          'r', jsonb_build_object('situacao', 'falou', 'intencao', 'cancelar', 'nps', 3),
          'acomp', jsonb_build_array(
            jsonb_build_object('id', 'cancelar', 'n', 'urgente', 'dias', 2, 'para', 'Gerente',
                               't', 'Cliente quer cancelar o cadastro')),
          'data', '01/01/2020', 'hora', '10:15', 'quando', '2020-01-01T13:15:00.000Z',
          'duracao_seg', 240, 'tentativas', 1, 'gps_lat', -16.68, 'gps_lon', -49.26,
          'gps_acc', 12.5, 'dist', 35),
        jsonb_build_object('cod', 'T0001', 'pesquisa', v_b, 'situacao', 'falou',
          'r', jsonb_build_object('situacao', 'falou', 'f_p1', 'o2', 'f_p3', 8),
          'acomp', jsonb_build_array(
            jsonb_build_object('id', 'f_p1', 'n', 'normal', 'dias', 7, 'para', 'Supervisor',
                               't', 'Tem geladeira da BAND: Nao')),
          'data', '01/01/2020', 'hora', '10:40'),
        jsonb_build_object('cod', 'T0003', 'situacao', 'fechado',
          'r', jsonb_build_object('situacao', 'fechado'), 'acomp', '[]'::jsonb,
          'data', '01/01/2020', 'hora', '11:00'),
        jsonb_build_object('cod', 'T0002', 'pesquisa', v_b, 'situacao', 'falou',
          'r', jsonb_build_object('situacao', 'falou')),
        jsonb_build_object('cod', 'T9999', 'situacao', 'falou', 'r', '{}'::jsonb)));
      if (j ->> 'gravadas')::int <> 3 or jsonb_array_length(j -> 'recusadas') <> 2
         or (j ->> 'acompanhamentos')::int <> 2 then
        raise exception 'gravar_pesquisas (primeiro envio): %', j;
      end if;
      if not exists (select 1 from jsonb_array_elements(j -> 'recusadas') e
                      where e ->> 'cod' = 'T0002' and e ->> 'pesquisa' = v_b) then
        raise exception 'gravar_pesquisas nao disse de qual pesquisa e a recusa: %', j -> 'recusadas';
      end if;
      if (select count(*) from rtm.pesquisa_respostas where pesquisa_id = v_a) <> 1
         or (select count(*) from rtm.pesquisa_respostas where pesquisa_id = v_b) <> 2 then
        raise exception 'as respostas nao ficaram separadas por pesquisa';
      end if;

      -- corrige a resposta do T0001 na pesquisa B: o acompanhamento dela e
      -- cancelado e o da pesquisa A continua aberto
      j := rtm.gravar_pesquisas(jsonb_build_array(
        jsonb_build_object('cod', 'T0001', 'pesquisa', v_b, 'situacao', 'falou',
          'r', jsonb_build_object('situacao', 'falou', 'f_p1', 'o1', 'f_p2', 'o2', 'f_p3', 9),
          'acomp', '[]'::jsonb, 'data', '01/01/2020', 'hora', '11:30', 'tentativas', 2)));
      if (j ->> 'atualizadas')::int <> 1 or (j ->> 'gravadas')::int <> 0 then
        raise exception 'gravar_pesquisas (correcao): %', j;
      end if;
      if (select count(*) from rtm.pesquisa_acompanhamentos
           where pesquisa_id = v_b and regra = 'f_p1' and status = 'cancelado') <> 1
         or (select count(*) from rtm.pesquisa_acompanhamentos
              where pesquisa_id = v_a and regra = 'cancelar' and status = 'aberto') <> 1 then
        raise exception 'os acompanhamentos de uma pesquisa se misturaram com os da outra';
      end if;

      -- troca de celular: o que ja foi respondido volta em cada pesquisa
      j := rtm.minhas_pesquisas(null);
      if jsonb_array_length(j -> 'pesquisas' -> 0 -> 'respostas') <> 2
         or jsonb_array_length(j -> 'pesquisas' -> 1 -> 'respostas') <> 1 then
        raise exception 'minhas_pesquisas nao devolveu as respostas ja enviadas';
      end if;

      -- ------------------------------------------------- o coordenador le
      perform set_config('request.jwt.claim.sub', v_coord_auth::text, true);
      j := rtm.pesquisa_dados(v_b, null, null);
      if jsonb_typeof(j -> 'pesquisa' -> 'perguntas') is distinct from 'array'
         or jsonb_array_length(j -> 'pesquisa' -> 'perguntas') <> 4
         or (j -> 'pesquisa' ->> 'formulario') is distinct from v_form
         or jsonb_array_length(j -> 'clientes') <> 2 or jsonb_array_length(j -> 'respostas') <> 2 then
        raise exception 'pesquisa_dados nao trouxe a pesquisa B inteira';
      end if;
      if (rtm.pesquisa_dados(null, null, null) -> 'pesquisa' ->> 'id') is distinct from v_b then
        raise exception 'pesquisa_dados sem dizer a pesquisa devia abrir a ativa mais nova';
      end if;
      j := rtm.pesquisas();
      if (select count(*) from jsonb_array_elements(j -> 'pesquisas') e
           where e ->> 'id' in (v_a, v_b) and e ->> 'status' = 'ativa') <> 2
         or not exists (select 1 from jsonb_array_elements(j -> 'pesquisas') e
                         where e ->> 'id' = v_b and e ->> 'formulario' = v_form
                           and (e ->> 'respostas')::int = 2) then
        raise exception 'pesquisas nao listou as duas ativas';
      end if;
      j := rtm.pesquisa_respostas_do_dia('01/01/2020');
      if (select count(*) from jsonb_array_elements(j -> 'respostas') e
           where e ->> 'pesquisa' in (v_a, v_b) and coalesce(e ->> 'nome', '') <> ''
             and e ->> 'devLogin' = v_dev_login) <> 3 then
        raise exception 'pesquisa_respostas_do_dia nao trouxe as 3 respostas do dia';
      end if;

      -- ------------------------------------------- encerrar, reativar, publicar
      j := rtm.pesquisa_ajustar(v_a, jsonb_build_object('status', 'encerrada'));
      if (select count(*) from rtm.pesquisas where status = 'ativa') <> 1 then
        raise exception 'encerrar a pesquisa A mexeu na B';
      end if;
      j := rtm.pesquisa_ajustar(v_a, jsonb_build_object('status', 'ativa', 'manter', true));
      if (select count(*) from rtm.pesquisas where status = 'ativa') <> 2 then
        raise exception 'reativar com "manter" encerrou a outra pesquisa';
      end if;
      j := rtm.pesquisa_ajustar(v_a, jsonb_build_object('status', 'encerrada'));
      j := rtm.pesquisa_ajustar(v_a, jsonb_build_object('status', 'ativa'));
      if not exists (select 1 from rtm.pesquisas where id = v_a and status = 'ativa')
         or exists (select 1 from rtm.pesquisas where id = v_b and status = 'ativa') then
        raise exception 'reativar sem "manter" devia encerrar a outra pesquisa';
      end if;

      -- a frente da pesquisa encerrada some do app
      perform set_config('request.jwt.claim.sub', v_dev_auth::text, true);
      j := rtm.minhas_frentes();
      if not exists (select 1 from jsonb_array_elements(j -> 'frentes') e where e ->> 'id' = v_a)
         or exists (select 1 from jsonb_array_elements(j -> 'frentes') e where e ->> 'id' = v_b) then
        raise exception 'minhas_frentes devia trazer so a frente da pesquisa ativa';
      end if;

      -- publicar sem "manter" encerra a que esta ativa, como sempre foi
      perform set_config('request.jwt.claim.sub', v_coord_auth::text, true);
      j := rtm.pesquisa_publicar(jsonb_build_object('nome', 'AUTOTESTE r07 C', 'escopo', 'teste',
             'clientes', jsonb_build_array(
               jsonb_build_object('cod', 'T0004', 'nome', 'Cliente de teste 4', 'rota', 'T97',
                                  'dev', v_dev_login))));
      v_c := j ->> 'id';
      if v_c is null or v_c in (v_a, v_b)
         or (select count(*) from rtm.pesquisas where status = 'ativa') <> 1
         or not exists (select 1 from rtm.pesquisas where id = v_c and status = 'ativa') then
        raise exception 'publicar sem "manter" devia deixar so a pesquisa nova ativa';
      end if;

      raise exception 'AUTOTESTE_OK';
    exception when others then
      -- chegar aqui desfaz tudo o que o ensaio gravou
      if sqlerrm <> 'AUTOTESTE_OK' then
        raise exception 'PARE AQUI: o autoteste do r07 falhou (%). Nada foi alterado.', sqlerrm;
      end if;
      v_res := 'passou em ' || to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI');
    end;
  end if;

  if exists (select 1 from rtm.pesquisas where nome like 'AUTOTESTE r07%')
     or exists (select 1 from rtm.formularios where nome like 'AUTOTESTE r07%')
     or exists (select 1 from rtm.pesquisa_clientes where cod in ('T0001', 'T0002', 'T0003', 'T0004', 'T0009')) then
    raise exception 'PARE AQUI: sobrou linha do autoteste do r07. Nada foi alterado.';
  end if;
  -- (as respostas podem ter aumentado: o time pode enviar enquanto o arquivo roda)
  if (select count(*) from rtm.pesquisas where status = 'ativa') <> v_ativas
     or (select count(*) from rtm.pesquisa_respostas) < v_respostas then
    raise exception 'PARE AQUI: as pesquisas de verdade nao ficaram como estavam depois do autoteste do r07. Nada foi alterado.';
  end if;

  insert into rtm.app_meta (chave, valor) values ('r07_autoteste', v_res)
  on conflict (chave) do update set valor = excluded.valor, ajustado_em = now();
end $$;

update rtm.app_meta set valor = 'r07', ajustado_em = now() where chave = 'versao_schema';

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- Esperado: 2 tabelas novas "fechada"; 13 funcoes "liberada so para quem esta
-- logado"; 1 ajudante "ninguem chama de fora"; 0 funcoes liberadas sem login;
-- trava de uma pesquisa so "retirada"; autoteste "passou em ..."; nenhuma
-- linha de teste; a pesquisa que esta em campo continua ativa, com as mesmas
-- respostas de antes; versao r07.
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
   where n.nspname = 'rtm' and c.relkind = 'r' and c.relname in ('formularios', 'frentes')
  union all
  select 2, 'funcao ' || p.proname,
         case when has_function_privilege('authenticated', p.oid, 'execute')
                   and not has_function_privilege('anon', p.oid, 'execute')
              then 'liberada so para quem esta logado' else 'ATENCAO: confira' end
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'rtm'
     and p.proname in ('minhas_frentes', 'minhas_pesquisas', 'minha_pesquisa', 'gravar_pesquisas',
                       'frentes', 'frentes_salvar', 'formularios', 'formulario_salvar',
                       'pesquisa_publicar', 'pesquisa_ajustar', 'pesquisas', 'pesquisa_dados',
                       'pesquisa_respostas_do_dia')
  union all
  select 3, 'ajudante ' || p.proname,
         case when not has_function_privilege('authenticated', p.oid, 'execute')
                   and not has_function_privilege('anon', p.oid, 'execute')
              then 'ninguem chama de fora' else 'ATENCAO: confira' end
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'rtm' and p.proname = '_formulario_confere'
  union all
  select 4, 'funcoes do rtm liberadas sem login',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 5, 'trava de uma pesquisa ativa so',
         case when to_regclass('rtm.pesquisas_uma_ativa') is null then 'retirada'
              else 'ATENCAO: ainda existe' end
  union all
  select 6, 'autoteste', coalesce((select valor from rtm.app_meta where chave = 'r07_autoteste'), 'ATENCAO: nao rodou')
  union all
  select 7, 'linhas de teste que sobraram',
         ((select count(*) from rtm.pesquisas where nome like 'AUTOTESTE%')
          + (select count(*) from rtm.formularios where nome like 'AUTOTESTE%')
          + (select count(*) from rtm.pesquisa_clientes where cod like 'T000%'))::text
  union all
  select 8, 'pesquisas ativas',
         (select count(*)::text || coalesce(' (' || string_agg(id, ', ' order by criada_em) || ')', '')
            from rtm.pesquisas where status = 'ativa')
  union all
  select 9, 'pesquisas publicadas ao todo', (select count(*)::text from rtm.pesquisas)
  union all
  select 10, 'respostas guardadas', (select count(*)::text from rtm.pesquisa_respostas)
  union all
  select 11, 'formularios guardados', (select count(*)::text from rtm.formularios)
  union all
  select 12, 'frentes com ordem ou prazo', (select count(*)::text from rtm.frentes)
  union all
  select 13, 'versao do esquema', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
