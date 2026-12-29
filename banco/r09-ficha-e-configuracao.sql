-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r09 FICHA DO CLIENTE E CONFIGURACAO DA CATEGORIA
-- Rodar no SQL Editor do Supabase, inteiro, DEPOIS do r08.
-- Pode rodar de novo sem problema, enquanto o r10 nao tiver sido rodado.
--
-- ARQUIVO RECRIADO em 28/12/2026 a partir do que as telas do portal 2.5.0 e do
-- app 3.3.0 pedem ao banco. Nao e o arquivo original, que nao veio no pacote.
--
-- O QUE ESTE ARQUIVO FAZ
--   1. Cada categoria ganha uma configuracao (rtm.categorias.config), que diz ao
--      portal e ao app o que mostrar.
--   2. Cada cliente de uma missao pode levar a ficha completa da base ("dados"):
--      cadastro, contato, endereco, equipe de vendas e o WhatsApp do consultor.
--   3. Troca 6 funcoes do r08 pela versao que le e grava esses dois campos.
--   Nada do que ja foi gravado e apagado.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.app_meta') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r08', 'r09')) then
    raise exception 'PARE AQUI: rode os arquivos em ordem, ate o r08, antes deste. Nada foi alterado.';
  end if;
end $$;

begin;

alter table rtm.categorias add column if not exists config jsonb not null default '{}'::jsonb;
alter table rtm.pesquisa_clientes add column if not exists dados jsonb;

-- as categorias do desenvolvedor, agora com a configuracao
create or replace function rtm._categorias_do_dev(p_dev uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'nome', k.nome, 'cor', k.cor, 'codigo', l.codigo,
                                               'config', k.config)
                            order by k.ordem), '[]'::jsonb)
    from rtm.vinculos l join rtm.categorias k on k.id = l.categoria_id
   where l.desenvolvedor_id = p_dev and l.fim is null
$$;

create or replace function rtm.estrutura() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform rtm._exige_coord();
  return jsonb_build_object('ok', true,
    'categorias', coalesce((select jsonb_agg(jsonb_build_object(
        'id', k.id, 'nome', k.nome, 'prefixo', k.prefixo, 'cor', k.cor, 'ordem', k.ordem, 'config', k.config,
        'responsavel', case when k.responsavel_id is not null then 'c:' || k.responsavel_id end) order by k.ordem)
      from rtm.categorias k), '[]'::jsonb),
    'pessoas', coalesce((select jsonb_agg(x order by x ->> 'nome') from (
        select jsonb_build_object('id', 'c:' || c.id, 'nome', c.nome, 'cargo', coalesce(c.cargo, ''),
                                  'email', c.email, 'admin', c.admin) as x
          from rtm.coordenadores c where c.ativo
        union all
        select jsonb_build_object('id', 'd:' || d.id, 'nome', d.nome, 'login', d.login, 'email', d.email,
                                  'ativo', d.ativo)
          from rtm.desenvolvedores d) p), '[]'::jsonb),
    'vinculos', coalesce((select jsonb_agg(jsonb_build_object(
        'id', l.id, 'categoria', l.categoria_id, 'codigo', l.codigo,
        'pessoa', case when l.desenvolvedor_id is not null then 'd:' || l.desenvolvedor_id end,
        'inicio', to_char(l.inicio, 'YYYY-MM-DD'), 'fim', to_char(l.fim, 'YYYY-MM-DD'))
        order by l.categoria_id, length(l.codigo), l.codigo, l.criado_em)
      from rtm.vinculos l), '[]'::jsonb));
end $$;

create or replace function rtm.pesquisa_publicar(p_pesquisa jsonb, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_coord uuid := rtm._exige_coord();
  v_cat text := rtm._cat_escrita(p_categoria);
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
  if exists (select 1 from jsonb_array_elements(p_pesquisa -> 'clientes') c where length((c -> 'dados')::text) > 20000) then
    raise exception 'Ha cliente com ficha grande demais. Nada foi publicado.';
  end if;

  -- as perguntas proprias
  if v_perg is not null and jsonb_typeof(v_perg) = 'null' then v_perg := null; end if;
  if v_form is not null and not exists (select 1 from rtm.formularios where id = v_form and categoria_id = v_cat) then
    raise exception 'Formulario % nao encontrado. Nada foi publicado.', v_form;
  end if;
  if v_form is not null and v_perg is null then
    raise exception 'A pesquisa veio com o formulario mas sem as perguntas. Nada foi publicado.';
  end if;
  if v_perg is not null then
    perform rtm._formulario_confere(v_perg);
  end if;

  if v_manter and (select count(*) from rtm.pesquisas where status = 'ativa' and categoria_id = v_cat) >= 8 then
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
     where status = 'ativa' and categoria_id = v_cat;
  end if;
  insert into rtm.pesquisas (categoria_id, id, nome, escopo, base_versao, criada_por, formulario_id, perguntas)
  values (v_cat, v_id, left(rtm._t(p_pesquisa, 'nome'), 120), left(rtm._t(p_pesquisa, 'escopo'), 300),
          left(rtm._t(p_pesquisa, 'baseVersao'), 60), v_coord, v_form, v_perg);

  insert into rtm.pesquisa_clientes (pesquisa_id, cod, nome, lat, lon, rota, bairro, cidade,
                                     segmento, consultor, sv, gc, dados, desenvolvedor_id)
  select v_id, btrim(c ->> 'cod'), rtm._t(c, 'nome'), rtm._n(c ->> 'lat'), rtm._n(c ->> 'lon'),
         rtm._t(c, 'rota'), rtm._t(c, 'bairro'), rtm._t(c, 'cidade'), rtm._t(c, 'seg'),
         rtm._t(c, 'consultor'), rtm._t(c, 'sv'), rtm._t(c, 'gc'),
         case when jsonb_typeof(c -> 'dados') = 'object' then c -> 'dados' end,
         (select d.id from rtm.desenvolvedores d where d.login = lower(btrim(c ->> 'dev'))
             and exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = d.id and l.categoria_id = v_cat and l.fim is null))
    from jsonb_array_elements(p_pesquisa -> 'clientes') c;
  get diagnostics n = row_count;

  return jsonb_build_object('ok', true, 'id', v_id, 'versao', v_id || '.1', 'clientes', n);
end $function$;

create or replace function rtm.pesquisa_ajustar(p_id text, p_mudanca jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  -- so quem cuida da categoria da pesquisa mexe nela (a de antes das categorias, so o administrador)
  if p.categoria_id is null then
    if not rtm._sou_admin() then raise exception 'Pesquisa % nao encontrada.', p_id; end if;
  else
    perform rtm._cat_escrita(p.categoria_id);
  end if;

  if rtm._t(p_mudanca, 'nome') is not null then
    update rtm.pesquisas set nome = left(rtm._t(p_mudanca, 'nome'), 120) where id = p_id;
  end if;

  if v_status = 'encerrada' then
    update rtm.pesquisas set status = 'encerrada', encerrada_em = now() where id = p_id;
  elsif v_status = 'ativa' then
    if coalesce((p_mudanca ->> 'manter') = 'true', false) then
      if (select count(*) from rtm.pesquisas where status = 'ativa' and id <> p_id
            and categoria_id is not distinct from p.categoria_id) >= 8 then
        raise exception 'Ja ha 8 pesquisas ativas. Encerre uma antes de reativar outra. Nada foi alterado.';
      end if;
    else
      update rtm.pesquisas set status = 'encerrada', encerrada_em = now(), atualizada_em = now()
       where status = 'ativa' and id <> p_id and categoria_id is not distinct from p.categoria_id;
    end if;
    update rtm.pesquisas set status = 'ativa', encerrada_em = null where id = p_id;
  elsif v_status is not null then
    raise exception 'Situacao % desconhecida. Nada foi alterado.', v_status;
  end if;

  if jsonb_typeof(p_mudanca -> 'rotas') = 'object' then
    for k, v_login in select key, lower(btrim(value)) from jsonb_each_text(p_mudanca -> 'rotas') loop
      v_dev := null;
      if coalesce(v_login, '') <> '' then
        select x.id into v_dev from rtm.desenvolvedores x where x.login = v_login and x.ativo
           and (p.categoria_id is null or exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = x.id
                                                    and l.categoria_id = p.categoria_id and l.fim is null));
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
                                            segmento, consultor, sv, gc, dados, desenvolvedor_id)
    select p_id, btrim(c ->> 'cod'), rtm._t(c, 'nome'), rtm._n(c ->> 'lat'), rtm._n(c ->> 'lon'),
           rtm._t(c, 'rota'), rtm._t(c, 'bairro'), rtm._t(c, 'cidade'), rtm._t(c, 'seg'),
           rtm._t(c, 'consultor'), rtm._t(c, 'sv'), rtm._t(c, 'gc'),
           case when jsonb_typeof(c -> 'dados') = 'object' then c -> 'dados' end,
           (select d.id from rtm.desenvolvedores d where d.login = lower(btrim(c ->> 'dev'))
               and (p.categoria_id is null or exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = d.id
                                                        and l.categoria_id = p.categoria_id and l.fim is null)))
      from jsonb_array_elements(p_mudanca -> 'clientes') c
    on conflict (pesquisa_id, cod) do update set
      nome = excluded.nome, lat = excluded.lat, lon = excluded.lon, rota = excluded.rota,
      bairro = excluded.bairro, cidade = excluded.cidade, segmento = excluded.segmento,
      consultor = excluded.consultor, sv = excluded.sv, gc = excluded.gc,
      dados = coalesce(excluded.dados, t.dados),
      desenvolvedor_id = excluded.desenvolvedor_id;
    get diagnostics n_cli = row_count;
  end if;

  update rtm.pesquisas set revisao = revisao + 1, atualizada_em = now() where id = p_id
  returning * into p;
  return jsonb_build_object('ok', true, 'id', p.id, 'versao', p.id || '.' || p.revisao,
                            'status', p.status, 'redistribuidos', n_dist, 'clientes', n_cli);
end $function$;

create or replace function rtm.minhas_pesquisas(p_versoes jsonb DEFAULT NULL::jsonb, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dev uuid := rtm._exige_dev();
  v_cat text := rtm._cat_app(p_categoria);
  p record;
  v_versao text;
  saida jsonb := '[]'::jsonb;
begin
  for p in
    select q.id, q.nome, q.revisao, q.perguntas
      from rtm.pesquisas q
      left join rtm.frentes f on f.id = q.id and f.categoria_id = q.categoria_id
     where q.status = 'ativa' and q.categoria_id = v_cat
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
                   'consultor', coalesce(c.consultor, ''), 'sv', coalesce(c.sv, ''),
                   'gc', coalesce(c.gc, ''), 'dados', c.dados) order by c.rota, c.nome, c.cod)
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
end $function$;

create or replace function rtm.minha_pesquisa(p_versao text DEFAULT NULL::text, p_categoria text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dev uuid := rtm._exige_dev();
  v_cat text := rtm._cat_app(p_categoria);
  p rtm.pesquisas;
  v_versao text;
begin
  select q.* into p
    from rtm.pesquisas q
    left join rtm.frentes f on f.id = q.id and f.categoria_id = q.categoria_id
   where q.status = 'ativa' and q.perguntas is null and q.categoria_id = v_cat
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
               'consultor', coalesce(c.consultor, ''), 'sv', coalesce(c.sv, ''),
               'gc', coalesce(c.gc, ''), 'dados', c.dados) order by c.rota, c.nome, c.cod)
        from rtm.pesquisa_clientes c
       where c.pesquisa_id = p.id and c.desenvolvedor_id = v_dev),
    'respostas', coalesce((
      select jsonb_agg(rtm._pesquisa_resposta_json(r, null) order by r.recebido_em)
        from rtm.pesquisa_respostas r
        join rtm.pesquisa_clientes c on c.pesquisa_id = r.pesquisa_id and c.cod = r.cod
       where r.pesquisa_id = p.id and c.desenvolvedor_id = v_dev), '[]'::jsonb));
end $function$;

-- ============================================================================
-- QUEM PODE CHAMAR O QUE
-- ============================================================================
-- as funcoes trocadas continuam com as permissoes do r08; repetidas por seguranca
revoke execute on function rtm._categorias_do_dev(uuid) from public, anon, authenticated;
revoke execute on function
  rtm.estrutura(),
  rtm.pesquisa_publicar(jsonb, text),
  rtm.pesquisa_ajustar(text, jsonb),
  rtm.minhas_pesquisas(jsonb, text),
  rtm.minha_pesquisa(text, text)
from public, anon, authenticated;
grant execute on function
  rtm.estrutura(),
  rtm.pesquisa_publicar(jsonb, text),
  rtm.pesquisa_ajustar(text, jsonb),
  rtm.minhas_pesquisas(jsonb, text),
  rtm.minha_pesquisa(text, text)
to authenticated;

update rtm.app_meta set valor = 'r09', ajustado_em = now() where chave = 'versao_schema';
notify pgrst, 'reload schema';

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- ============================================================================
select item, resultado from (
select 1 as o, 'funcao ' || p.proname as item,
         case when has_function_privilege('authenticated', p.oid, 'execute')
               and not has_function_privilege('anon', p.oid, 'execute')
              then 'liberada so para quem esta logado' else 'ATENCAO: permissao errada' end as resultado
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'rtm' and p.proname in ('estrutura', 'pesquisa_publicar', 'pesquisa_ajustar', 'minhas_pesquisas', 'minha_pesquisa')
  union all
  select 2, 'colunas novas (esperado: 2)', (select count(*)::text from information_schema.columns
    where table_schema = 'rtm' and ((table_name = 'categorias' and column_name = 'config')
       or (table_name = 'pesquisa_clientes' and column_name = 'dados')))
  union all
  select 8, 'funcoes do rtm liberadas sem login (esperado: 0)',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 9, 'versao do esquema (esperado: r09)', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
