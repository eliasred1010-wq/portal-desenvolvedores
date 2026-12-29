-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r11 POSICAO DA EQUIPE E ALERTAS DE PARADO
-- Rodar no SQL Editor do Supabase, inteiro, DEPOIS do r10.
-- Pode rodar de novo sem problema, enquanto o r12 nao tiver sido rodado.
--
-- ARQUIVO RECRIADO em 28/12/2026 a partir do que as telas do portal 2.5.0 e do
-- app 3.3.0 pedem ao banco. Nao e o arquivo original, que nao veio no pacote.
--
-- O QUE ESTE ARQUIVO FAZ
--   1. Cria rtm.posicoes (a localizacao que o app manda, com o app aberto e no
--      horario de trabalho) e rtm.alertas (os alertas que o gestor ja analisou).
--   2. Funcao do app: posicoes_gravar.
--   3. Funcoes do portal: aovivo_posicoes, alertas, alerta_tratar e monitor_salvar
--      (os parametros: minutos parado, jornada, almoco, dias).
--   Quem decide se alguem esta parado sao as telas; o banco guarda os pontos.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.app_meta') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r10', 'r11')) then
    raise exception 'PARE AQUI: rode os arquivos em ordem, ate o r10, antes deste. Nada foi alterado.';
  end if;
end $$;

begin;

create table if not exists rtm.posicoes (
  desenvolvedor_id uuid not null references rtm.desenvolvedores(id),
  em               timestamptz not null,
  lat              double precision not null check (lat between -90 and 90),
  lon              double precision not null check (lon between -180 and 180),
  acc              real,
  recebido_em      timestamptz not null default now(),
  primary key (desenvolvedor_id, em)
);
create table if not exists rtm.alertas (
  categoria_id     text not null references rtm.categorias(id),
  desenvolvedor_id uuid not null references rtm.desenvolvedores(id),
  data             date not null,
  inicio           time not null,
  fim              time,
  minutos          integer,
  lat              double precision,
  lon              double precision,
  nota             text,
  tratado_por      uuid references rtm.coordenadores(id),
  tratado_em       timestamptz not null default now(),
  primary key (categoria_id, desenvolvedor_id, data, inicio)
);
alter table rtm.posicoes enable row level security;
alter table rtm.alertas enable row level security;

-- o app manda ate 500 pontos por vez; ponto repetido ou invalido e ignorado
create or replace function rtm.posicoes_gravar(p_pontos jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_dev uuid := rtm._exige_dev(); n int;
begin
  if p_pontos is null or jsonb_typeof(p_pontos) <> 'array' then raise exception 'Envio sem a lista de posicoes.'; end if;
  if jsonb_array_length(p_pontos) > 500 then raise exception 'Mande no maximo 500 posicoes por envio.'; end if;
  insert into rtm.posicoes (desenvolvedor_id, em, lat, lon, acc)
  select v_dev, x.em, x.lat, x.lon, x.acc
    from (select rtm._momento(p ->> 'em') as em, rtm._n(p ->> 'lat') as lat, rtm._n(p ->> 'lon') as lon,
                 case when rtm._n(p ->> 'acc') between 0 and 1000000 then rtm._n(p ->> 'acc') end as acc
            from jsonb_array_elements(p_pontos) p) x
   where x.em between now() - interval '30 days' and now() + interval '10 minutes'
     and x.lat between -90 and 90 and x.lon between -180 and 180
  on conflict do nothing;
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'gravadas', n);
end $$;

create or replace function rtm.aovivo_posicoes(p_data text default null, p_categoria text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_cat text := rtm._cat_portal(p_categoria);
  v_dia date := coalesce(rtm._data(p_data), (now() at time zone 'America/Sao_Paulo')::date);
begin
  return jsonb_build_object('ok', true, 'data', to_char(v_dia, 'YYYY-MM-DD'),
    'monitor', (select k.config -> 'monitor' from rtm.categorias k where k.id = v_cat),
    'devs', coalesce((select jsonb_agg(jsonb_build_object('login', d.login, 'pontos', coalesce((
          select jsonb_agg(jsonb_build_array(to_char(p.em at time zone 'America/Sao_Paulo', 'HH24:MI:SS'), p.lat, p.lon) order by p.em)
            from rtm.posicoes p where p.desenvolvedor_id = d.id
             and p.em >= (v_dia::timestamp at time zone 'America/Sao_Paulo')
             and p.em < ((v_dia + 1)::timestamp at time zone 'America/Sao_Paulo')), '[]'::jsonb)) order by d.ordem)
      from rtm.desenvolvedores d
     where exists (select 1 from rtm.vinculos l where l.desenvolvedor_id = d.id and l.fim is null
                      and (v_cat = 'todas' or l.categoria_id = v_cat))), '[]'::jsonb));
end $$;

create or replace function rtm.alertas(p_de text default null, p_ate text default null, p_categoria text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_cat text := rtm._cat_portal(p_categoria);
  v_ate date := coalesce(rtm._data(p_ate), (now() at time zone 'America/Sao_Paulo')::date);
  v_de date := coalesce(rtm._data(p_de), v_ate - 7);
begin
  return jsonb_build_object('ok', true, 'alertas', coalesce((
    select jsonb_agg(jsonb_build_object('login', d.login, 'data', to_char(a.data, 'YYYY-MM-DD'),
             'inicio', to_char(a.inicio, 'HH24:MI'), 'fim', coalesce(to_char(a.fim, 'HH24:MI'), ''),
             'minutos', a.minutos, 'nota', coalesce(a.nota, ''), 'por', coalesce(c.nome, ''), 'em', a.tratado_em)
             order by a.data desc, a.inicio desc)
      from rtm.alertas a join rtm.desenvolvedores d on d.id = a.desenvolvedor_id
      left join rtm.coordenadores c on c.id = a.tratado_por
     where a.data between v_de and v_ate and (v_cat = 'todas' or a.categoria_id = v_cat)), '[]'::jsonb));
end $$;

create or replace function rtm.alerta_tratar(p_alerta jsonb, p_categoria text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  v_cat text := rtm._cat_escrita(p_categoria);
  v_dev uuid;
  v_dia date := rtm._data(p_alerta ->> 'data');
  v_ini time := rtm._hora(p_alerta ->> 'inicio');
begin
  select d.id into v_dev from rtm.desenvolvedores d join rtm.vinculos l on l.desenvolvedor_id = d.id
   where d.login = lower(rtm._t(p_alerta, 'login')) and l.categoria_id = v_cat and l.fim is null;
  if v_dev is null then raise exception 'Desenvolvedor nao encontrado nesta categoria.'; end if;
  if v_dia is null or v_ini is null then raise exception 'Alerta sem data ou sem horario.'; end if;
  insert into rtm.alertas as t (categoria_id, desenvolvedor_id, data, inicio, fim, minutos, lat, lon, nota, tratado_por)
  values (v_cat, v_dev, v_dia, v_ini, rtm._hora(p_alerta ->> 'fim'),
          least(greatest(round(rtm._n(p_alerta ->> 'minutos')), 0), 1440)::integer,
          rtm._n(p_alerta ->> 'lat'), rtm._n(p_alerta ->> 'lon'), left(rtm._t(p_alerta, 'nota'), 500), v_coord)
  on conflict (categoria_id, desenvolvedor_id, data, inicio) do update set
    fim = coalesce(excluded.fim, t.fim), minutos = coalesce(excluded.minutos, t.minutos),
    nota = excluded.nota, tratado_por = excluded.tratado_por, tratado_em = now();
  return jsonb_build_object('ok', true);
end $$;

create or replace function rtm.monitor_salvar(p_monitor jsonb, p_categoria text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_cat text := rtm._cat_escrita(p_categoria);
  r record;
  v double precision;
  v_dias jsonb;
  m jsonb := '{}'::jsonb;
begin
  for r in select * from (values ('paradoMin', 5, 600), ('atencaoMin', 1, 600), ('raioM', 20, 5000),
                                 ('almocoMin', 0, 240), ('semSinalMin', 5, 240), ('intervaloMin', 1, 60)) x(k, mi, ma) loop
    v := rtm._n(p_monitor ->> r.k);
    if v is null or v < r.mi or v > r.ma then
      raise exception 'Parametro % fora do permitido (de % a %). Nada foi salvo.', r.k, r.mi, r.ma;
    end if;
    m := m || jsonb_build_object(r.k, round(v));
  end loop;
  for r in select * from (values ('inicio'), ('fim'), ('almocoDe'), ('almocoAte')) x(k) loop
    if rtm._hora(p_monitor ->> r.k) is null then raise exception 'Horario invalido (%). Nada foi salvo.', r.k; end if;
    m := m || jsonb_build_object(r.k, to_char(rtm._hora(p_monitor ->> r.k), 'HH24:MI'));
  end loop;
  if (m ->> 'inicio') >= (m ->> 'fim') or (m ->> 'almocoDe') >= (m ->> 'almocoAte') then
    raise exception 'O horario de inicio precisa ser antes do fim. Nada foi salvo.';
  end if;
  if (m ->> 'atencaoMin')::int > (m ->> 'paradoMin')::int then
    raise exception 'A atencao (amarelo) precisa vir antes do alerta de parado. Nada foi salvo.';
  end if;
  if (m ->> 'semSinalMin')::int <= (m ->> 'intervaloMin')::int then
    raise exception 'O "sem sinal" precisa ser maior que o intervalo do GPS. Nada foi salvo.';
  end if;
  if jsonb_typeof(p_monitor -> 'dias') = 'array' then
    select jsonb_agg(x::int order by x::int) into v_dias
      from (select distinct x from jsonb_array_elements_text(p_monitor -> 'dias') x where x ~ '^[0-6]$') y;
  end if;
  if v_dias is null then raise exception 'Marque pelo menos um dia da semana. Nada foi salvo.'; end if;
  m := m || jsonb_build_object('dias', v_dias);
  update rtm.categorias set config = config || jsonb_build_object('monitor', m) where id = v_cat;
  return jsonb_build_object('ok', true, 'monitor', m);
end $$;

-- ============================================================================
-- QUEM PODE CHAMAR O QUE
-- ============================================================================
revoke all on rtm.posicoes, rtm.alertas from public, anon, authenticated;
revoke execute on function
  rtm.posicoes_gravar(jsonb),
  rtm.aovivo_posicoes(text, text),
  rtm.alertas(text, text, text),
  rtm.alerta_tratar(jsonb, text),
  rtm.monitor_salvar(jsonb, text)
from public, anon, authenticated;
grant execute on function
  rtm.posicoes_gravar(jsonb),
  rtm.aovivo_posicoes(text, text),
  rtm.alertas(text, text, text),
  rtm.alerta_tratar(jsonb, text),
  rtm.monitor_salvar(jsonb, text)
to authenticated;

update rtm.app_meta set valor = 'r11', ajustado_em = now() where chave = 'versao_schema';
notify pgrst, 'reload schema';

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- ============================================================================
select item, resultado from (
select 1 as o, 'tabela rtm.' || c.relname as item,
         case when c.relrowsecurity and not has_table_privilege('authenticated', c.oid, 'select')
                   and not has_table_privilege('anon', c.oid, 'select')
              then 'fechada' else 'ATENCAO: aberta' end as resultado
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'rtm' and c.relkind = 'r' and c.relname in ('posicoes', 'alertas')
  union all
  select 2 as o, 'funcao ' || p.proname as item,
         case when has_function_privilege('authenticated', p.oid, 'execute')
               and not has_function_privilege('anon', p.oid, 'execute')
              then 'liberada so para quem esta logado' else 'ATENCAO: permissao errada' end as resultado
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'rtm' and p.proname in ('posicoes_gravar', 'aovivo_posicoes', 'alertas', 'alerta_tratar', 'monitor_salvar')
  union all
  select 8, 'funcoes do rtm liberadas sem login (esperado: 0)',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 9, 'versao do esquema (esperado: r11)', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
