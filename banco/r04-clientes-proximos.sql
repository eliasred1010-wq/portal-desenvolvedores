-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r04 CLIENTES PROXIMOS COM MAIS INFORMACAO
-- Rodar no SQL Editor do Supabase do merch, inteiro, DEPOIS do r03.
-- Pode rodar de novo sem problema.
--
-- O QUE MUDA
--   Os "clientes BAND na regiao de hoje" passam a guardar tambem: segmento
--   (boteco, mercearia...), cidade, supervisao, gerencia e consultor da rota.
--   Sao 5 colunas novas em rtm.clientes_proximos (vazias nos roteiros ja
--   publicados) e 3 funcoes do r02 trocadas pela versao que grava e devolve
--   esses campos: publicar_roteiro, sincronizar e roteiro_completo.
--   Nada mais muda: as permissoes das funcoes continuam as mesmas.
--
-- DEPOIS DE RODAR
--   Publicar o roteiro de novo no painel, para os clientes proximos virem com
--   as informacoes novas. Roteiro antigo continua funcionando, so sem elas.
--   Nada do merch e tocado.
-- ============================================================================

do $$
begin
  if to_regclass('storage.buckets') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r03', 'r04')) then
    raise exception 'PARE AQUI: rode o r01, o r02 e o r03 antes deste arquivo. Nada foi alterado.';
  end if;
end $$;

begin;

alter table rtm.clientes_proximos
  add column if not exists segmento  text,
  add column if not exists cidade    text,
  add column if not exists sv        text,
  add column if not exists gc        text,
  add column if not exists consultor text;

create or replace function rtm.publicar_roteiro(p_plano jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  v_versao text := rtm._t(p_plano, 'versao');
  v_ids uuid[] := array[]::uuid[];
  v_login text;
  v_id uuid;
  v_falta text;
  n_cli int;
  n_viz int := 0;
  k text;
  m text[];
begin
  if v_versao is null then raise exception 'Plano sem versao. Nada foi publicado.'; end if;
  if exists (select 1 from rtm.roteiros_publicados where versao = v_versao) then
    raise exception 'A versao % ja foi publicada. Nada foi publicado.', v_versao;
  end if;
  if jsonb_typeof(p_plano -> 'clientes') <> 'array' or jsonb_array_length(p_plano -> 'clientes') = 0 then
    raise exception 'Plano sem clientes. Nada foi publicado.';
  end if;
  if jsonb_typeof(p_plano -> 'logins') <> 'array' then
    raise exception 'Plano sem a lista de logins dos desenvolvedores. Nada foi publicado.';
  end if;

  for v_login in select lower(btrim(x)) from jsonb_array_elements_text(p_plano -> 'logins') x loop
    select id into v_id from rtm.desenvolvedores where login = v_login and ativo;
    if v_id is null then
      raise exception 'Desenvolvedor % nao encontrado ou desativado. Nada foi publicado.', v_login;
    end if;
    v_ids := v_ids || v_id;
  end loop;

  select string_agg(distinct coalesce(c ->> 'dev', '?'), ', ') into v_falta
    from jsonb_array_elements(p_plano -> 'clientes') c
   where coalesce(c ->> 'dev', '') !~ '^[0-9]+$'
      or (c ->> 'dev')::int + 1 > cardinality(v_ids);
  if v_falta is not null then
    raise exception 'Cliente com posicao de desenvolvedor sem login (%). Nada foi publicado.', v_falta;
  end if;

  select string_agg(coalesce(c ->> 'cnpj', '(vazio)'), ', ') into v_falta
    from (select c from jsonb_array_elements(p_plano -> 'clientes') c
           where not rtm._cnpj_ok(rtm._cnpj(c ->> 'cnpj'))
              or coalesce(c ->> 'dia', '') !~ '^[0-9]+$' limit 5) x;
  if v_falta is not null then
    raise exception 'Cliente com CNPJ ou dia invalido (primeiros: %). Nada foi publicado.', v_falta;
  end if;

  insert into rtm.roteiros_publicados (versao, publicado_por, escopo, inicio, por_dia, devs, em_uso)
  values (v_versao, v_coord, rtm._t(p_plano, 'escopo'), rtm._data(p_plano ->> 'inicio'),
          round(rtm._n(p_plano ->> 'porDia'))::smallint,
          case when jsonb_typeof(p_plano -> 'devs') = 'array'
               then array(select jsonb_array_elements_text(p_plano -> 'devs')) end,
          false);

  insert into rtm.roteiro (versao, desenvolvedor_id, dev, nome_dev, dia, data, seq, cnpj, nome,
                           bairro, cidade, lat, lon, tel, cnae, rota, sv, gc, consultor,
                           prioridade, precisao)
  select v_versao, v_ids[(c ->> 'dev')::int + 1], (c ->> 'dev')::smallint,
         coalesce(p_plano -> 'devs' ->> ((c ->> 'dev')::int),
                  'Desenvolvedor ' || ((c ->> 'dev')::int + 1)),
         (c ->> 'dia')::smallint, rtm._data(c ->> 'data'), round(rtm._n(c ->> 'seq'))::smallint,
         rtm._cnpj(c ->> 'cnpj'), rtm._t(c, 'nome'), rtm._t(c, 'bairro'), rtm._t(c, 'cidade'),
         rtm._n(c ->> 'lat'), rtm._n(c ->> 'lon'), rtm._t(c, 'tel'), rtm._t(c, 'cnae'),
         rtm._t(c, 'rota'), rtm._t(c, 'sv'), rtm._t(c, 'gc'), rtm._t(c, 'consultor'),
         round(rtm._n(c ->> 'prioridade'))::smallint, round(rtm._n(c ->> 'precisao'))::smallint
    from jsonb_array_elements(p_plano -> 'clientes') c;
  get diagnostics n_cli = row_count;

  -- vizinhos: { "dev|dia": [ {cod, nome, lat, lon, rota, bairro, km}, ... ] }
  if jsonb_typeof(p_plano -> 'vizinhos') = 'object' then
    for k in select jsonb_object_keys(p_plano -> 'vizinhos') loop
      m := regexp_match(k, '^([0-9]+)\|([0-9]+)$');
      if m is null then
        raise exception 'Chave de vizinhos invalida (%). Nada foi publicado.', k;
      end if;
      insert into rtm.clientes_proximos (versao, dev, dia, cod, nome, lat, lon, rota, bairro, km,
                                         segmento, cidade, sv, gc, consultor)
      select v_versao, m[1]::smallint, m[2]::smallint, x ->> 'cod', rtm._t(x, 'nome'),
             rtm._n(x ->> 'lat'), rtm._n(x ->> 'lon'), rtm._t(x, 'rota'), rtm._t(x, 'bairro'),
             rtm._n(x ->> 'km'), rtm._t(x, 'segmento'), rtm._t(x, 'cidade'), rtm._t(x, 'sv'),
             rtm._t(x, 'gc'), rtm._t(x, 'consultor')
        from jsonb_array_elements(p_plano -> 'vizinhos' -> k) x
       where rtm._t(x, 'cod') is not null;
      n_viz := n_viz + (select count(*) from jsonb_array_elements(p_plano -> 'vizinhos' -> k) x
                         where rtm._t(x, 'cod') is not null);
    end loop;
  end if;

  update rtm.roteiros_publicados set clientes = n_cli, vizinhos = n_viz where versao = v_versao;
  update rtm.roteiros_publicados set em_uso = false where em_uso;
  update rtm.roteiros_publicados set em_uso = true where versao = v_versao;

  return jsonb_build_object('ok', true, 'versao', v_versao, 'clientes', n_cli, 'vizinhos', n_viz);
end $$;

create or replace function rtm.sincronizar(p_versao text default null, p_restaurar boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_dev uuid := rtm._exige_dev();
  d rtm.desenvolvedores;
  v_pub rtm.roteiros_publicados;
  v_pos smallint;
  saida jsonb;
begin
  select * into d from rtm.desenvolvedores where id = v_dev;
  select * into v_pub from rtm.roteiros_publicados where em_uso;

  saida := jsonb_build_object('ok', true,
    'versao', (select valor from rtm.app_meta where chave = 'versao_schema'),
    'servidor', now(),
    'eu', jsonb_build_object('login', d.login, 'nome', d.nome, 'ordem', d.ordem));

  if v_pub.versao is null then
    saida := saida || jsonb_build_object('plano', null);
  elsif p_versao is not null and p_versao = v_pub.versao then
    saida := saida || jsonb_build_object('planoAtual', true, 'planoVersao', v_pub.versao);
  else
    select r.dev into v_pos from rtm.roteiro r
     where r.versao = v_pub.versao and r.desenvolvedor_id = v_dev limit 1;
    saida := saida || jsonb_build_object('plano', jsonb_build_object(
      'versao', v_pub.versao,
      'inicio', coalesce(to_char(v_pub.inicio, 'YYYY-MM-DD'), ''),
      'porDia', v_pub.por_dia,
      'devs', coalesce(to_jsonb(v_pub.devs), '[]'::jsonb),
      'meuDev', v_pos,
      'clientes', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'cnpj', r.cnpj, 'nome', r.nome, 'bairro', r.bairro, 'cidade', r.cidade,
                 'lat', r.lat, 'lon', r.lon, 'tel', coalesce(r.tel, ''), 'cnae', r.cnae,
                 'rota', r.rota, 'sv', r.sv, 'gc', r.gc, 'consultor', r.consultor,
                 'prioridade', r.prioridade, 'precisao', r.precisao,
                 'dev', r.dev, 'dia', r.dia, 'seq', r.seq,
                 'data', coalesce(to_char(r.data, 'YYYY-MM-DD'), ''))
                 order by r.dia, r.seq)
          from rtm.roteiro r
         where r.versao = v_pub.versao and r.desenvolvedor_id = v_dev), '[]'::jsonb),
      'vizinhos', coalesce((
        select jsonb_object_agg(k, lista) from (
          select p.dev || '|' || p.dia as k,
                 jsonb_agg(jsonb_build_object('cod', p.cod, 'nome', p.nome, 'lat', p.lat,
                   'lon', p.lon, 'rota', coalesce(p.rota, ''), 'bairro', coalesce(p.bairro, ''),
                   'km', p.km, 'segmento', coalesce(p.segmento, ''), 'cidade', coalesce(p.cidade, ''),
                   'sv', coalesce(p.sv, ''), 'gc', coalesce(p.gc, ''), 'consultor', coalesce(p.consultor, '')) order by p.km) as lista
            from rtm.clientes_proximos p
           where p.versao = v_pub.versao and p.dev = v_pos
           group by p.dev, p.dia) x), '{}'::jsonb)));
  end if;

  saida := saida || jsonb_build_object('mensagens', coalesce((
    select jsonb_agg(rtm._msg_json(m) order by m.criado_em desc)
      from rtm.mensagens m
     where m.apagada_em is null
       and (m.para_desenvolvedor is null or m.para_desenvolvedor = v_dev)
       and (m.ativar_em is null or m.ativar_em <= now())
       and (m.expira_em is null or m.expira_em >= now())), '[]'::jsonb));

  if p_restaurar then
    saida := saida || jsonb_build_object(
      'visitas', coalesce((select jsonb_agg(rtm._visita_json(v, d.login) order by v.recebido_em desc)
                             from (select * from rtm.visitas where desenvolvedor_id = v_dev
                                    order by recebido_em desc limit 3000) v), '[]'::jsonb),
      'visitasTotal', (select count(*) from rtm.visitas where desenvolvedor_id = v_dev));
  end if;
  return saida;
end $$;

create or replace function rtm.roteiro_completo(p_versao text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_pub rtm.roteiros_publicados;
begin
  perform rtm._exige_coord();
  if p_versao is null then
    select * into v_pub from rtm.roteiros_publicados where em_uso;
  else
    select * into v_pub from rtm.roteiros_publicados where versao = p_versao;
  end if;
  if v_pub.versao is null then return jsonb_build_object('ok', true, 'plano', null); end if;
  return jsonb_build_object('ok', true, 'plano', jsonb_build_object(
    'versao', v_pub.versao,
    'inicio', coalesce(to_char(v_pub.inicio, 'YYYY-MM-DD'), ''),
    'porDia', v_pub.por_dia,
    'devs', coalesce(to_jsonb(v_pub.devs), '[]'::jsonb),
    'logins', coalesce((select jsonb_agg(l order by pos) from (
                 select distinct r.dev as pos, d.login as l from rtm.roteiro r
                   join rtm.desenvolvedores d on d.id = r.desenvolvedor_id
                  where r.versao = v_pub.versao) x), '[]'::jsonb),
    'emUso', v_pub.em_uso,
    'clientes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cnpj', r.cnpj, 'nome', r.nome, 'bairro', r.bairro, 'cidade', r.cidade,
               'lat', r.lat, 'lon', r.lon, 'tel', coalesce(r.tel, ''), 'cnae', r.cnae,
               'rota', r.rota, 'sv', r.sv, 'gc', r.gc, 'consultor', r.consultor,
               'prioridade', r.prioridade, 'precisao', r.precisao,
               'dev', r.dev, 'dia', r.dia, 'seq', r.seq,
               'data', coalesce(to_char(r.data, 'YYYY-MM-DD'), ''))
               order by r.dev, r.dia, r.seq)
        from rtm.roteiro r where r.versao = v_pub.versao), '[]'::jsonb),
    'vizinhos', coalesce((
      select jsonb_object_agg(k, lista) from (
        select p.dev || '|' || p.dia as k,
               jsonb_agg(jsonb_build_object('cod', p.cod, 'nome', p.nome, 'lat', p.lat,
                 'lon', p.lon, 'rota', coalesce(p.rota, ''), 'bairro', coalesce(p.bairro, ''),
                   'km', p.km, 'segmento', coalesce(p.segmento, ''), 'cidade', coalesce(p.cidade, ''),
                   'sv', coalesce(p.sv, ''), 'gc', coalesce(p.gc, ''), 'consultor', coalesce(p.consultor, '')) order by p.km) as lista
          from rtm.clientes_proximos p where p.versao = v_pub.versao
         group by p.dev, p.dia) x), '{}'::jsonb)));
end $$;

update rtm.app_meta set valor = 'r04', ajustado_em = now() where chave = 'versao_schema';

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- Esperado: 5 colunas novas; as 3 funcoes com os campos novos e liberadas
-- para quem esta logado; versao r04.
-- ============================================================================
select item, resultado from (
  select 1 as o, 'colunas novas em clientes_proximos' as item,
         (select count(*)::text from information_schema.columns
           where table_schema = 'rtm' and table_name = 'clientes_proximos'
             and column_name in ('segmento', 'cidade', 'sv', 'gc', 'consultor')) || ' de 5' as resultado
  union all
  select 2, 'funcao ' || p.proname,
         case when pg_get_functiondef(p.oid) like '%segmento%'
                   and has_function_privilege('authenticated', p.oid, 'execute')
              then 'atualizada e liberada' else 'ATENCAO: confira' end
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'rtm' and p.proname in ('publicar_roteiro', 'sincronizar', 'roteiro_completo')
  union all
  select 3, 'versao do esquema rtm', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
