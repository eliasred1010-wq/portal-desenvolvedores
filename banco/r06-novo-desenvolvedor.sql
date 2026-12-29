-- ============================================================================
-- RTM - DESENVOLVEDORES COMERCIAIS - r06 NOVO DESENVOLVEDOR PELO PORTAL
-- Rodar no SQL Editor do Supabase do merch, inteiro, DEPOIS do r05.
-- Pode rodar de novo sem problema.
--
-- O QUE ESTE ARQUIVO FAZ
--   Cria 1 funcao nova: rtm.desenvolvedor_criar(login, nome).
--   Com ela o coordenador cadastra um desenvolvedor novo pelo portal, sem
--   precisar entrar no Supabase. A funcao:
--     - so atende o coordenador;
--     - confere o login (letras minusculas, numeros, ponto, traco) e o nome;
--     - monta o e-mail de acesso como <login>@band.com.br, igual aos atuais;
--     - recusa login repetido;
--     - recusa se JA existir no Supabase uma conta com esse e-mail que nao
--       foi criada pelo portal (para ninguem "guardar lugar" num login);
--     - da ao novo cadastro o proximo numero de ordem (4, 5, 6...).
--   A CONTA (e-mail e senha) e criada pelo proprio portal logo em seguida,
--   pelo cadastro oficial do Supabase. A senha provisoria nao passa por esta
--   funcao e nao fica guardada em tabela nenhuma.
--   No primeiro acesso o desenvolvedor cria a senha dele e o PIN, como hoje.
--
-- O QUE ESTE ARQUIVO NAO FAZ
--   Nao muda nenhuma tabela nem funcao que ja existe. Nao cria nem altera
--   conta nenhuma. Nao toca no merch (pasta "public") nem na auditoria.
--
-- AUTOTESTE
--   Antes de terminar, faz um ensaio com um login de mentira: cria, repete,
--   tenta login invalido e login que ja existe. O ensaio e desfeito em
--   seguida. Se falhar, o arquivo para com "PARE AQUI" e NADA e alterado.
--
-- DEPOIS DE RODAR
--   O Band Auditoria manda um aviso "Banco rtm: mudou de r05 para r06". E
--   esperado.
-- ============================================================================

do $$
begin
  if to_regclass('rtm.app_meta') is null
     or not exists (select 1 from rtm.app_meta where chave = 'versao_schema' and valor in ('r05', 'r06')) then
    raise exception 'PARE AQUI: rode o r01 ate o r05 antes deste arquivo. Nada foi alterado.';
  end if;
end $$;

begin;

-- Cadastra um desenvolvedor novo. Devolve o e-mail de acesso e se a conta ja
-- existe no Supabase (para o portal saber se ainda precisa criar a conta).
-- Chamar de novo com o mesmo login e o mesmo nome, enquanto ele ainda nao
-- entrou no app, nao da erro: serve para o portal repetir o passo da conta
-- se a internet cair no meio.
create or replace function rtm.desenvolvedor_criar(p_login text, p_nome text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_login text := lower(btrim(coalesce(p_login, '')));
  v_nome text := btrim(coalesce(p_nome, ''));
  v_email text;
  d rtm.desenvolvedores;
  v_conta boolean;
begin
  perform rtm._exige_coord();
  if v_login !~ '^[a-z0-9][a-z0-9._-]{1,29}$' then
    raise exception 'Login invalido. Use de 2 a 30 letras minusculas, numeros, ponto ou traco, sem espaco (exemplo: dc4).';
  end if;
  if length(v_nome) < 3 or length(v_nome) > 80 then
    raise exception 'Escreva o nome do desenvolvedor (de 3 a 80 letras).';
  end if;
  v_email := v_login || '@band.com.br';
  v_conta := exists (select 1 from auth.users u where lower(u.email) = v_email);

  select * into d from rtm.desenvolvedores where login = v_login or email = v_email;
  if found then
    -- mesmo cadastro, ainda sem ninguem ter entrado: repete sem erro
    if d.login = v_login and d.nome = v_nome and d.auth_id is null and d.ativo then
      return jsonb_build_object('ok', true, 'login', d.login, 'email', d.email, 'nome', d.nome,
                                'ordem', d.ordem, 'contaCriada', v_conta, 'jaExistia', true);
    end if;
    raise exception 'O login % ja existe (%). Escolha outro.', v_login, d.nome;
  end if;

  if v_conta then
    raise exception 'Ja existe no Supabase uma conta com o e-mail %, que nao foi criada pelo portal. Escolha outro login.', v_email;
  end if;

  insert into rtm.desenvolvedores (login, email, nome, ordem)
  values (v_login, v_email, v_nome, (select coalesce(max(x.ordem), 0) + 1 from rtm.desenvolvedores x))
  returning * into d;

  return jsonb_build_object('ok', true, 'login', d.login, 'email', d.email, 'nome', d.nome,
                            'ordem', d.ordem, 'contaCriada', false, 'jaExistia', false);
end $$;

revoke execute on function rtm.desenvolvedor_criar(text, text) from public, anon, authenticated;
grant execute on function rtm.desenvolvedor_criar(text, text) to authenticated;

-- ============================================================================
-- AUTOTESTE (um ensaio com um login de mentira, desfeito logo em seguida)
-- ============================================================================
do $$
declare
  v_coord_auth uuid;
  v_dev_auth uuid;
  v_antes int;
  j jsonb;
  v_res text;
  v_erro text;
begin
  select auth_id into v_coord_auth from rtm.coordenadores
   where ativo and auth_id is not null order by criado_em limit 1;
  select auth_id into v_dev_auth from rtm.desenvolvedores
   where ativo and auth_id is not null order by ordem limit 1;
  select count(*) into v_antes from rtm.desenvolvedores;

  if v_coord_auth is null then
    v_res := 'NAO RODOU: falta um coordenador com conta ligada';
  else
    begin
      perform set_config('request.jwt.claim.sub', v_coord_auth::text, true);

      -- cria
      j := rtm.desenvolvedor_criar('  ZZ-Ensaio.R06 ', '  Ensaio do r06  ');
      if (j ->> 'login') <> 'zz-ensaio.r06' or (j ->> 'email') <> 'zz-ensaio.r06@band.com.br'
         or (j ->> 'nome') <> 'Ensaio do r06' or (j ->> 'contaCriada') <> 'false'
         or (j ->> 'ordem')::int <> (select max(ordem) from rtm.desenvolvedores)
         or (select count(*) from rtm.desenvolvedores) <> v_antes + 1 then
        raise exception 'criar devolveu %', j;
      end if;
      if not exists (select 1 from rtm.desenvolvedores
                      where login = 'zz-ensaio.r06' and ativo and auth_id is null and not senha_propria) then
        raise exception 'o cadastro novo nao ficou como esperado';
      end if;

      -- repete igual: nao cria outro e nao da erro
      j := rtm.desenvolvedor_criar('zz-ensaio.r06', 'Ensaio do r06');
      if (j ->> 'jaExistia') <> 'true' or (select count(*) from rtm.desenvolvedores) <> v_antes + 1 then
        raise exception 'repetir o mesmo cadastro devolveu %', j;
      end if;

      -- mesmo login com outro nome: recusa
      v_erro := null;
      begin
        perform rtm.desenvolvedor_criar('zz-ensaio.r06', 'Outra pessoa');
      exception when others then v_erro := sqlerrm;
      end;
      if v_erro is null or v_erro not like '%ja existe%' then
        raise exception 'login repetido com outro nome nao foi recusado (%)', coalesce(v_erro, 'sem erro');
      end if;

      -- login que ja e de um desenvolvedor de verdade: recusa
      v_erro := null;
      begin
        perform rtm.desenvolvedor_criar('dc1', 'Qualquer nome');
      exception when others then v_erro := sqlerrm;
      end;
      if v_erro is null or v_erro not like '%ja existe%' then
        raise exception 'o login dc1 nao foi recusado (%)', coalesce(v_erro, 'sem erro');
      end if;

      -- login invalido e nome vazio: recusa
      v_erro := null;
      begin
        perform rtm.desenvolvedor_criar('com espaco', 'Nome Valido');
      exception when others then v_erro := sqlerrm;
      end;
      if v_erro is null or v_erro not like 'Login invalido%' then
        raise exception 'login com espaco nao foi recusado (%)', coalesce(v_erro, 'sem erro');
      end if;
      v_erro := null;
      begin
        perform rtm.desenvolvedor_criar('zz-ensaio2', '  ');
      exception when others then v_erro := sqlerrm;
      end;
      if v_erro is null or v_erro not like 'Escreva o nome%' then
        raise exception 'nome vazio nao foi recusado (%)', coalesce(v_erro, 'sem erro');
      end if;

      -- quem nao e coordenador nao cria
      if v_dev_auth is not null then
        perform set_config('request.jwt.claim.sub', v_dev_auth::text, true);
        v_erro := null;
        begin
          perform rtm.desenvolvedor_criar('zz-ensaio3', 'Nome Valido');
        exception when others then v_erro := sqlerrm;
        end;
        if v_erro is null or v_erro not like 'Sem acesso ao painel%' then
          raise exception 'um desenvolvedor conseguiu chamar a funcao (%)', coalesce(v_erro, 'sem erro');
        end if;
      end if;

      raise exception 'AUTOTESTE_OK';
    exception when others then
      -- chegar aqui desfaz tudo o que o ensaio gravou
      if sqlerrm <> 'AUTOTESTE_OK' then
        raise exception 'PARE AQUI: o autoteste do r06 falhou (%). Nada foi alterado.', sqlerrm;
      end if;
      v_res := 'passou em ' || to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI');
    end;
  end if;

  if (select count(*) from rtm.desenvolvedores) <> v_antes
     or exists (select 1 from rtm.desenvolvedores where login like 'zz-ensaio%') then
    raise exception 'PARE AQUI: sobrou cadastro do autoteste do r06. Nada foi alterado.';
  end if;

  insert into rtm.app_meta (chave, valor) values ('r06_autoteste', v_res)
  on conflict (chave) do update set valor = excluded.valor, ajustado_em = now();
end $$;

update rtm.app_meta set valor = 'r06', ajustado_em = now() where chave = 'versao_schema';

commit;

-- ============================================================================
-- CONFERENCIA (o Supabase mostra so este resultado)
-- Esperado: funcao "liberada so para quem esta logado"; autoteste "passou em
-- ..."; nenhum cadastro de ensaio; os mesmos desenvolvedores de antes;
-- nenhuma funcao do rtm liberada sem login; versao r06.
-- ============================================================================
select item, resultado from (
  select 1 as o, 'funcao desenvolvedor_criar' as item,
         coalesce((select case when has_function_privilege('authenticated', p.oid, 'execute')
                                    and not has_function_privilege('anon', p.oid, 'execute')
                               then 'liberada so para quem esta logado' else 'ATENCAO: confira' end
                     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname = 'rtm' and p.proname = 'desenvolvedor_criar'), 'ATENCAO: nao existe') as resultado
  union all
  select 2, 'autoteste', coalesce((select valor from rtm.app_meta where chave = 'r06_autoteste'), 'ATENCAO: nao rodou')
  union all
  select 3, 'cadastros de ensaio que sobraram',
         (select count(*)::text from rtm.desenvolvedores where login like 'zz-ensaio%')
  union all
  select 4, 'desenvolvedores cadastrados',
         (select count(*) || ' (' || string_agg(login, ', ' order by ordem) || ')' from rtm.desenvolvedores)
  union all
  select 5, 'funcoes do rtm liberadas sem login',
         (select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'rtm' and has_function_privilege('anon', p.oid, 'execute'))
  union all
  select 6, 'versao do esquema rtm', (select valor from rtm.app_meta where chave = 'versao_schema')
) x
order by o, item;
