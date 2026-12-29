-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r10 BASES DE ATENDIMENTO
-- Rodar no SQL Editor do Supabase, inteiro, DEPOIS do r09.
-- Pode rodar de novo sem problema, enquanto o r11 nao tiver sido rodado.
--
-- ARQUIVO RECRIADO em 28/12/2026 a partir do que as telas do portal 2.5.0 e do
-- app 3.3.0 pedem ao banco. Nao e o arquivo original, que nao veio no pacote.
--
-- O QUE ESTE ARQUIVO FAZ
--   1. Cria rtm.bases (uma linha por planilha importada) e rtm.base_clientes (os
--      clientes de cada uma). As duas nascem fechadas.
--   2. Funcoes do portal: bases, base_salvar e base_linhas. Importar de novo o
--      mesmo mes substitui a base anterior, que fica guardada no historico.
--   3. Liga, em todas as categorias, o modo de trabalho do guia para gestores: o
--      menu mostra "Clientes <categoria>" (em Digital, "Cliente B2B") e a
--      Prospeccao antiga, que dependia da base do mapa, sai do menu.
--      So na primeira vez; depois disso nao mexe mais na configuracao.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.app_meta') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r09', 'r10')) then
    raise exception 'PARE AQUI: rode os arquivos em ordem, ate o r09, antes deste. Nada foi alterado.';
  end if;
end $$;

begin;

create table if not exists rtm.bases (
  id           bigint generated always as identity primary key,
  categoria_id text not null references rtm.categorias(id),
  mes          text not null check (mes ~ '^20[0-9]{2}-(0[1-9]|1[0-2])$'),
  nome         text not null check (btrim(nome) <> ''),
  arquivo      text,
  total        integer not null,
  resumo       jsonb not null default '{}'::jsonb,
  situacao     text not null default 'em_uso' check (situacao in ('em_uso', 'substituida')),
  enviada_em   timestamptz not null default now(),
  enviada_por  uuid references rtm.coordenadores(id)
);
create unique index if not exists bases_uma_em_uso on rtm.bases (categoria_id, mes) where situacao = 'em_uso';

create table if not exists rtm.base_clientes (
  base_id bigint not null references rtm.bases(id) on delete cascade,
  ordem   integer not null,
  cod     text not null check (cod ~ '^[0-9A-Za-z._-]{1,20}$'),
  linha   jsonb not null,      -- o cliente como veio da planilha, com todas as colunas
  primary key (base_id, cod)
);
alter table rtm.bases enable row level security;
alter table rtm.base_clientes enable row level security;

-- a configuracao das categorias (so na primeira vez)
update rtm.categorias set config = config || jsonb_build_object('semProspeccao', true,
         'nomePesquisa', case when id = 'digital' then 'Cliente B2B' else 'Clientes ' || nome end)
 where not exists (select 1 from rtm.app_meta where chave = 'r10_config');
insert into rtm.app_meta (chave, valor) values ('r10_config', 'feito') on conflict (chave) do nothing;

create or replace function rtm.bases(p_categoria text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_cat text := rtm._cat_portal(p_categoria);
begin
  return jsonb_build_object('ok', true, 'bases', coalesce((
    select jsonb_agg(jsonb_build_object('id', b.id, 'categoria', b.categoria_id, 'mes', b.mes, 'nome', b.nome,
             'arquivo', coalesce(b.arquivo, ''), 'total', b.total, 'resumo', b.resumo, 'situacao', b.situacao,
             'enviadaEm', b.enviada_em, 'enviadaPor', coalesce(c.nome, ''))
             order by b.mes desc, (b.situacao = 'em_uso') desc, b.enviada_em desc)
      from rtm.bases b left join rtm.coordenadores c on c.id = b.enviada_por
     where v_cat = 'todas' or b.categoria_id = v_cat), '[]'::jsonb));
end $$;

create or replace function rtm.base_salvar(p_base jsonb, p_categoria text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_coord uuid := rtm._exige_coord();
  v_cat text := rtm._cat_escrita(p_categoria);
  v_l jsonb := p_base -> 'linhas';
  v_mes text := rtm._t(p_base, 'mes');
  v_falta text;
  v_id bigint;
  n int;
begin
  if v_mes is null or v_mes !~ '^20[0-9]{2}-(0[1-9]|1[0-2])$' then
    raise exception 'Mes da base invalido. Nada foi gravado.';
  end if;
  if rtm._t(p_base, 'nome') is null then raise exception 'De um nome para a base. Nada foi gravado.'; end if;
  if v_l is null or jsonb_typeof(v_l) <> 'array' or jsonb_array_length(v_l) = 0 then
    raise exception 'A base veio sem clientes. Nada foi gravado.';
  end if;
  if jsonb_array_length(v_l) > 8000 then
    raise exception 'A base pode ter no maximo 8000 clientes (vieram %). Nada foi gravado.', jsonb_array_length(v_l);
  end if;
  select string_agg(coalesce(nullif(btrim(c ->> 'cod'), ''), '(vazio)'), ', ') into v_falta
    from (select c from jsonb_array_elements(v_l) c
           where coalesce(btrim(c ->> 'cod'), '') !~ '^[0-9A-Za-z._-]{1,20}$' limit 5) x;
  if v_falta is not null then
    raise exception 'Cliente com codigo invalido (primeiros: %). Nada foi gravado.', v_falta;
  end if;
  select string_agg(cod, ', ') into v_falta
    from (select btrim(c ->> 'cod') as cod from jsonb_array_elements(v_l) c group by 1 having count(*) > 1 limit 5) x;
  if v_falta is not null then
    raise exception 'Cliente repetido na base (primeiros: %). Nada foi gravado.', v_falta;
  end if;
  if exists (select 1 from jsonb_array_elements(v_l) c where length(c::text) > 20000) then
    raise exception 'Ha cliente com informacao grande demais. Nada foi gravado.';
  end if;

  update rtm.bases set situacao = 'substituida'
   where categoria_id = v_cat and mes = v_mes and situacao = 'em_uso';
  insert into rtm.bases (categoria_id, mes, nome, arquivo, total, resumo, enviada_por)
  values (v_cat, v_mes, left(rtm._t(p_base, 'nome'), 120), left(rtm._t(p_base, 'arquivo'), 200),
          jsonb_array_length(v_l),
          case when jsonb_typeof(p_base -> 'resumo') = 'object' then p_base -> 'resumo' else '{}'::jsonb end, v_coord)
  returning id into v_id;
  insert into rtm.base_clientes (base_id, ordem, cod, linha)
  select v_id, x.o, btrim(x.c ->> 'cod'), x.c from jsonb_array_elements(v_l) with ordinality x(c, o);
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'id', v_id, 'total', n);
end $$;

create or replace function rtm.base_linhas(p_id bigint, p_categoria text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_cat text := rtm._cat_portal(p_categoria);
  b rtm.bases;
begin
  select * into b from rtm.bases x where x.id = p_id and (v_cat = 'todas' or x.categoria_id = v_cat);
  if b.id is null then raise exception 'Base nao encontrada.'; end if;
  return jsonb_build_object('ok', true, 'id', b.id, 'mes', b.mes, 'nome', b.nome,
    'linhas', coalesce((select jsonb_agg(l.linha order by l.ordem) from rtm.base_clientes l where l.base_id = b.id), '[]'::jsonb));
end $$;

-- ============================================================================
-- QUEM PODE CHAMAR O QUE
-- ============================================================================
revoke all on rtm.bases, rtm.base_clientes from public, anon, authenticated;
revoke all on all sequences in schema rtm from public, anon, authenticated;
revoke execute on function
  rtm.bases(text),
  rtm.base_salvar(jsonb, text),
  rtm.base_linhas(bigint, text)
from public, anon, authenticated;
grant execute on function
  rtm.bases(text),
  rtm.base_salvar(jsonb, text),
  rtm.base_linhas(bigint, text)
to authenticated;

update rtm.app_meta set valor = 'r10', ajustado_em = now() where chave = 'versao_schema';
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
   where n.nspname = 'rtm' and c.relkind = 'r' and c.relname in ('bases', 'base_clientes')
  union all
  select 2 as o, 'funcao ' || p.proname as item,
         case when has_function_privilege('authenticated', p.oid, 'execute')
               and not has_function_privilege('anon', p.oid, 'execute')
              then 'liberada so para quem esta logado' else 'ATENCAO: permissao errada' end as resultado
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'rtm' and p.proname in ('bases', 'base_salvar', 'base_linhas')
  union all
  select 3, 'categoria ' || k.nome, 'menu: ' || coalesce(k.config ->> 'nomePesquisa', 'Pesquisa') from rtm.categorias k
  union all
  select 8, 'funcoes do rtm liberadas sem login (esperado: 0)',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 9, 'versao do esquema (esperado: r10)', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
