-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r12 BASE E ROTA DO DIA NO AO VIVO
-- Rodar no SQL Editor do Supabase, inteiro, DEPOIS do r11.
-- Pode rodar de novo sem problema, enquanto o r13 nao tiver sido rodado.
--
-- ARQUIVO RECRIADO em 28/12/2026 a partir do que as telas do portal 2.5.0 e do
-- app 3.3.0 pedem ao banco. Nao e o arquivo original, que nao veio no pacote.
--
-- O QUE ESTE ARQUIVO FAZ
--   Cria a funcao aovivo_plano: para cada desenvolvedor, quantos clientes da base
--   ja foram atendidos e quantos da rota do dia foram feitos.
--     - conta as missoes publicadas em "Planejar atendimento" (a rota de cada
--       cliente comeca com "Dia N") que ainda estao no prazo na data pedida;
--     - fechado, ausente, so funcionario e so a noite ficam em "Voltar" no app e
--       por isso nao contam como feitos;
--     - na segunda data da rota (o retorno) so conta quem foi atendido naquele dia.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.app_meta') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r11', 'r12')) then
    raise exception 'PARE AQUI: rode os arquivos em ordem, ate o r11, antes deste. Nada foi alterado.';
  end if;
end $$;

begin;

create or replace function rtm.aovivo_plano(p_data text default null, p_categoria text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_cat text := rtm._cat_portal(p_categoria);
  v_dia date := coalesce(rtm._data(p_data), (now() at time zone 'America/Sao_Paulo')::date);
  v_dm text := to_char(v_dia, 'DD/MM');
begin
  return jsonb_build_object('ok', true, 'data', to_char(v_dia, 'YYYY-MM-DD'), 'devs', coalesce((
    with cli as (
      select c.pesquisa_id, c.cod, c.desenvolvedor_id, c.rota, (regexp_match(c.rota, '^(Dia [0-9]+)'))[1] as dia_n,
             regexp_match(c.rota, '([0-9]{2}/[0-9]{2})(?: e ([0-9]{2}/[0-9]{2}))?$') as datas
        from rtm.pesquisas q
        join rtm.pesquisa_clientes c on c.pesquisa_id = q.id
        left join rtm.frentes f on f.id = q.id and f.categoria_id = q.categoria_id
       where q.categoria_id is not null and (v_cat = 'todas' or q.categoria_id = v_cat)
         and c.rota ~ '^Dia [0-9]+ ' and c.desenvolvedor_id is not null
         and (q.criada_em at time zone 'America/Sao_Paulo')::date <= v_dia
         and (q.encerrada_em is null or (q.encerrada_em at time zone 'America/Sao_Paulo')::date >= v_dia)
         and (f.prazo is null or f.prazo >= v_dia)
    ), reg as (
      select r.pesquisa_id, r.cod, r.data, r.situacao from rtm.pesquisa_respostas r
       where r.pesquisa_id in (select pesquisa_id from cli)
      union all
      select r.pesquisa_id, r.cod, (a.linha ->> 'data')::date, a.linha ->> 'situacao'
        from rtm.pesquisa_respostas_anteriores a join rtm.pesquisa_respostas r on r.id = a.resposta_id
       where r.pesquisa_id in (select pesquisa_id from cli)
    ), feito as (
      select pesquisa_id, cod, bool_or(data <= v_dia) as ate, bool_or(data = v_dia) as no_dia
        from reg where situacao not in ('funcionario', 'ausente', 'fechado', 'noturno') group by 1, 2
    ), linha as (
      select cli.*, coalesce(feito.ate, false) as ate,
             coalesce(v_dm = any (datas), false) as hoje,
             case when datas[1] = v_dm then coalesce(feito.ate, false) else coalesce(feito.no_dia, false) end as ok_hoje
        from cli left join feito using (pesquisa_id, cod)
    )
    select jsonb_agg(jsonb_build_object('login', x.login, 'total', x.total, 'atendidos', x.atendidos,
             'hojeTotal', x.hoje_total, 'hojeFeitos', x.hoje_feitos, 'hojeDia', coalesce(x.hoje_dia, '')) order by x.ordem)
      from (select d.login, d.ordem, count(*) as total, count(*) filter (where ate) as atendidos,
                   count(*) filter (where hoje) as hoje_total, count(*) filter (where hoje and ok_hoje) as hoje_feitos,
                   min(dia_n) filter (where hoje) as hoje_dia
              from linha join rtm.desenvolvedores d on d.id = linha.desenvolvedor_id
             group by d.login, d.ordem) x), '[]'::jsonb));
end $$;

-- ============================================================================
-- QUEM PODE CHAMAR O QUE
-- ============================================================================
revoke execute on function
  rtm.aovivo_plano(text, text)
from public, anon, authenticated;
grant execute on function
  rtm.aovivo_plano(text, text)
to authenticated;

update rtm.app_meta set valor = 'r12', ajustado_em = now() where chave = 'versao_schema';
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
   where n.nspname = 'rtm' and p.proname in ('aovivo_plano')
  union all
  select 8, 'funcoes do rtm liberadas sem login (esperado: 0)',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 9, 'versao do esquema (esperado: r12)', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
